import Foundation
import RSVPCore

// Writes the ISSUE-03 comparison sheet (Markdown) for Comparison/japanese-texts.json:
// each text chunked by NaturalLanguageChunker and BudouXChunker, shown blind as
// A/B. The side alternates per text and the key is printed at the end.
// Usage: swift run chunk-comparison <texts.json> > sheet.md

struct Input: Decodable {
    struct Text: Decodable {
        let id: String
        let genre: String
        let text: String
    }
    let texts: [Text]
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: chunk-comparison <texts.json>\n".utf8))
    exit(64)
}

let input = try JSONDecoder().decode(
    Input.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let naturalLanguage = NaturalLanguageChunker()
let budoux = try BudouXChunker()

func summary(_ chunks: [String]) -> String {
    let lengths = chunks.map(\.count)
    let average = lengths.isEmpty ? 0 : Double(lengths.reduce(0, +)) / Double(lengths.count)
    return "\(chunks.count) 個・平均 \(String(format: "%.1f", average)) 文字・最長 \(lengths.max() ?? 0) 文字"
}

func line(_ chunks: [String]) -> String {
    chunks.map { "`\($0)`" }.joined(separator: " ")
}

var key: [String] = []
print("## 比較（方式は伏せてある）\n")
for (index, item) in input.texts.enumerated() {
    let pair = (naturalLanguage.chunks(for: item.text), budoux.chunks(for: item.text))
    let budouxIsA = index % 2 == 1
    let (a, b) = budouxIsA ? (pair.1, pair.0) : (pair.0, pair.1)
    key.append("| \(index + 1) | \(item.id) | \(budouxIsA ? "BudouX" : "NaturalLanguage") | \(budouxIsA ? "NaturalLanguage" : "BudouX") |")
    print("### \(index + 1). \(item.genre)（\(item.id)）\n")
    print("> \(item.text)\n")
    print("- A（\(summary(a))）: \(line(a))")
    print("- B（\(summary(b))）: \(line(b))")
    print("- 選択: [ ] A　[ ] B\n")
}
print("## 鍵（選び終えてから見る）\n")
print("| # | id | A | B |")
print("| --- | --- | --- | --- |")
key.forEach { print($0) }
