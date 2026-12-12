import Foundation
import Testing
@testable import RSVPCore

/// Golden fixtures recorded from the legacy reader by Scripts/record-legacy-fixtures.sh.
/// Neutral fixtures must match on every platform; the OS fixture is a regression
/// test for NaturalLanguage-based chunking on the macOS version it was recorded on.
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

@Suite("OS-dependent golden fixtures")
struct OSGoldenFixtureTests {
    @Test func naturalLanguageChunkingMatchesRecording() throws {
        let fixture = try #require(Fixtures.load("os/tokenize-macos27") as? [String: Any])
        let cases = try #require(fixture["cases"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        for item in cases {
            let input = try #require(item["input"] as? String)
            let expected = try #require(item["tokens"] as? [String])
            #expect(NaturalLanguageChunker().chunks(for: input) == expected, "input: \(input)")
        }
    }
}
