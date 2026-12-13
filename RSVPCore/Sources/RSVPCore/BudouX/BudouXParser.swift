// Derived from BudouX (https://github.com/google/budoux), budoux/parser.py at
// commit bc38e2d. Copyright 2021 Google LLC. Licensed under the Apache License,
// Version 2.0; see Resources/BudouX/LICENSE and NOTICE. Changed: ported to
// Swift, inference only.

import Foundation

/// Swift port of the BudouX phrase parser (google/budoux, Apache-2.0), inference only.
/// Mirrors `budoux/parser.py` at commit bc38e2d: the same feature window, the same
/// transparent U+200B, and no boundary inside a grapheme cluster. Offsets count
/// Unicode scalars, as Python `str` indices do. Platform-independent: no OS
/// tokenizer and no network access.
public struct BudouXParser: Sendable {
    public typealias Model = [String: [String: Int]]

    /// Feature keys are packed Unicode scalars (21 bits each, at most three), so
    /// lookups never fold canonically equivalent strings together the way
    /// `String` dictionary keys would.
    private typealias Table = [UInt64: Int]

    private static let invisibleFormatScalars: Set<UInt32> = [0x200B]
    private static let extendNotMark: Set<UInt32> = [0x200C, 0x0E33, 0x0EB3, 0xFF9E, 0xFF9F]
    private static let markCategories: Set<Unicode.GeneralCategory> = [
        .nonspacingMark, .spacingMark, .enclosingMark,
    ]

    private let tables: [String: Table]
    private let totalScore: Int

    public init(model: Model) {
        var tables: [String: Table] = [:]
        var total = 0
        for (feature, entries) in model {
            var table: Table = [:]
            for (key, score) in entries {
                table[Self.pack(key.unicodeScalars.map(\.value))] = score
                total += score
            }
            tables[feature] = table
        }
        self.tables = tables
        self.totalScore = total
    }

    public init(modelData: Data) throws {
        self.init(model: try JSONDecoder().decode(Model.self, from: modelData))
    }

    /// Phrase boundaries as Unicode scalar offsets into `sentence`.
    public func boundaries(in sentence: String) -> [Int] {
        var chars: [UInt32] = []
        var offsets: [Int] = []
        for (index, scalar) in sentence.unicodeScalars.enumerated()
        where !Self.invisibleFormatScalars.contains(scalar.value) {
            chars.append(scalar.value)
            offsets.append(index)
        }

        let uw1 = tables["UW1"] ?? [:], uw2 = tables["UW2"] ?? [:], uw3 = tables["UW3"] ?? [:]
        let uw4 = tables["UW4"] ?? [:], uw5 = tables["UW5"] ?? [:], uw6 = tables["UW6"] ?? [:]
        let bw1 = tables["BW1"] ?? [:], bw2 = tables["BW2"] ?? [:], bw3 = tables["BW3"] ?? [:]
        let tw1 = tables["TW1"] ?? [:], tw2 = tables["TW2"] ?? [:]
        let tw3 = tables["TW3"] ?? [:], tw4 = tables["TW4"] ?? [:]

        func score(_ table: Table, _ scalars: UInt32...) -> Int {
            table[Self.pack(scalars)] ?? 0
        }

        var boundaries: [Int] = []
        let n = chars.count
        guard n > 1 else { return [] }
        for i in 1..<n {
            var total = -totalScore
            if i > 2 {
                total += 2 * score(uw1, chars[i - 3])
                total += 2 * score(tw1, chars[i - 3], chars[i - 2], chars[i - 1])
            }
            if i > 1 {
                total += 2 * score(uw2, chars[i - 2])
                total += 2 * score(bw1, chars[i - 2], chars[i - 1])
                total += 2 * score(tw2, chars[i - 2], chars[i - 1], chars[i])
            }
            total += 2 * score(uw3, chars[i - 1])
            total += 2 * score(uw4, chars[i])
            total += 2 * score(bw2, chars[i - 1], chars[i])
            if i + 1 < n {
                total += 2 * score(uw5, chars[i + 1])
                total += 2 * score(bw3, chars[i], chars[i + 1])
                total += 2 * score(tw3, chars[i - 1], chars[i], chars[i + 1])
            }
            if i + 2 < n {
                total += 2 * score(uw6, chars[i + 2])
                total += 2 * score(tw4, chars[i], chars[i + 1], chars[i + 2])
            }
            if total > 0 && !Self.continuesCluster(chars, offsets, i) {
                boundaries.append(offsets[i])
            }
        }
        return boundaries
    }

    /// Phrases of `sentence`; joining them gives back the input, scalar for scalar.
    public func parse(_ sentence: String) -> [String] {
        guard !sentence.isEmpty else { return [] }
        let scalars = Array(sentence.unicodeScalars)
        var chunks: [String] = []
        var start = 0
        for boundary in boundaries(in: sentence) {
            chunks.append(Self.string(scalars[start..<boundary]))
            start = boundary
        }
        chunks.append(Self.string(scalars[start...]))
        return chunks
    }

    private static func string(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    private static func pack(_ scalars: [UInt32]) -> UInt64 {
        scalars.reduce(0) { ($0 << 21) | UInt64($1) }
    }

    /// Whether chars[i] continues the grapheme cluster before it (parser.py
    /// `_continues_cluster`).
    private static func continuesCluster(_ chars: [UInt32], _ offsets: [Int], _ i: Int) -> Bool {
        if offsets[i - 1] + 1 != offsets[i] { return false }
        let ch = chars[i]
        if ch == 0x200D || chars[i - 1] == 0x200D { return true }
        let regionalIndicators: ClosedRange<UInt32> = 0x1F1E6...0x1F1FF
        if regionalIndicators.contains(ch) {
            var j = i - 1
            while j >= 0, regionalIndicators.contains(chars[j]), offsets[j] + 1 == offsets[j + 1] {
                j -= 1
            }
            return (i - j) % 2 == 0
        }
        if ch < 0x0300 { return ch == 0x0A && chars[i - 1] == 0x0D }
        if (0x4E00...0x9FFF).contains(ch) { return false }
        if (0x1F3FB...0x1F3FF).contains(ch) || (0xE0020...0xE007F).contains(ch) || extendNotMark.contains(ch) {
            return true
        }
        guard let scalar = Unicode.Scalar(ch) else { return false }
        return markCategories.contains(scalar.properties.generalCategory)
    }
}

extension BudouXParser {
    public enum ModelError: Error { case missingResource }

    /// The bundled Japanese model (`Resources/BudouX/ja.json`, next to its LICENSE).
    public static func japaneseModelURL() throws -> URL {
        guard let url = Bundle.module.url(forResource: "ja", withExtension: "json", subdirectory: "BudouX") else {
            throw ModelError.missingResource
        }
        return url
    }

    public static func japanese() throws -> BudouXParser {
        try BudouXParser(modelData: Data(contentsOf: japaneseModelURL()))
    }
}
