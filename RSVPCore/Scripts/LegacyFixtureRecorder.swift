// Records golden fixtures from the legacy reader implementation (assets/*.swift).
// Compiled by record-legacy-fixtures.sh together with the functions it extracts
// from assets/rsvp.swift; it never imports the new RSVPCore package, so the
// fixtures are an independent record of the legacy behavior.
import Foundation

struct Inputs: Decodable {
    let texts: [String]
    let markdown: [String]
    let timing: [[TimingValue]]
    let quizOutputs: [String]
}

enum TimingValue: Decodable {
    case text(String)
    case number(Int)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Int.self) {
            self = .number(value)
        } else {
            self = .text(try container.decode(String.self))
        }
    }
}

let arguments = CommandLine.arguments
guard arguments.count == 4 else {
    FileHandle.standardError.write(Data("usage: recorder <inputs.json> <neutral-dir> <os-fixture.json>\n".utf8))
    exit(2)
}

let inputs = try JSONDecoder().decode(Inputs.self, from: Data(contentsOf: URL(fileURLWithPath: arguments[1])))
let neutralDirectory = URL(fileURLWithPath: arguments[2])
let osFixture = URL(fileURLWithPath: arguments[3])

func write(_ value: Any, to url: URL) throws {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    try (data + Data("\n".utf8)).write(to: url)
}

let urlCases = inputs.texts.map { ["input": $0, "output": RSVPTextCleaner.removingURLs(from: $0)] }
try write(urlCases, to: neutralDirectory.appendingPathComponent("url-removal.json"))

let markdownCases = inputs.markdown.map { ["input": $0, "output": removingMarkdownSyntax(from: $0)] }
try write(markdownCases, to: neutralDirectory.appendingPathComponent("markdown-removal.json"))

var timingCases: [[String: Any]] = []
for pair in inputs.timing {
    guard pair.count == 2, case .text(let token) = pair[0], case .number(let wpm) = pair[1] else {
        fatalError("timing input must be [token, wpm]")
    }
    timingCases.append(["token": token, "wordsPerMinute": wpm, "seconds": pause(for: token, at: wpm)])
}
try write(timingCases, to: neutralDirectory.appendingPathComponent("timing.json"))

var quizCases: [[String: Any]] = []
for output in inputs.quizOutputs {
    do {
        let quiz = try RSVPQuiz.decode(output)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let object = try JSONSerialization.jsonObject(with: encoder.encode(quiz))
        quizCases.append(["input": output, "quiz": object])
    } catch {
        quizCases.append(["input": output, "error": "\(error)"])
    }
}
try write(quizCases, to: neutralDirectory.appendingPathComponent("quiz-decoding.json"))

let tokenizeCases = inputs.texts.map { ["input": $0, "tokens": tokenize($0)] as [String: Any] }
let osVersion = ProcessInfo.processInfo.operatingSystemVersion
try write([
    "recordedOn": "macOS \(osVersion.majorVersion).\(osVersion.minorVersion)",
    "cases": tokenizeCases,
], to: osFixture)

print("recorded \(urlCases.count) url, \(markdownCases.count) markdown, \(timingCases.count) timing, \(quizCases.count) quiz, \(tokenizeCases.count) tokenize cases")
