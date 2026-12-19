import Foundation

/// Picks the language the AI should answer in from the text itself, so a Japanese note gets a
/// Japanese summary and quiz even when the app's screens are in English.
public enum ContentLanguage {
    /// One Japanese character carries roughly as much as a short Latin word, so Japanese wins
    /// once it reaches a third of the Latin letter count.
    static let latinLettersPerJapaneseCharacter = 3

    /// The text's language, or nil when it has no letters to judge by (numbers, symbols, a bare link).
    public static func detect(_ source: String) -> ResolvedLanguage? {
        var japanese = 0
        var latin = 0
        for scalar in TextCleaner.removingURLs(from: source).unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30FF, 0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xFF66...0xFF9F:
                japanese += 1  // hiragana, katakana, CJK ideographs, half-width katakana
            case 0x41...0x5A, 0x61...0x7A:
                latin += 1
            default:
                continue
            }
        }
        guard japanese + latin > 0 else { return nil }
        return japanese * latinLettersPerJapaneseCharacter >= latin ? .japanese : .english
    }
}
