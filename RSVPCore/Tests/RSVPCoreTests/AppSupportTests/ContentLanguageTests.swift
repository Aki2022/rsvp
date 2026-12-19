import Testing
@testable import RSVPCore

@Suite("ContentLanguage: the language the AI should answer in")
struct ContentLanguageTests {
    @Test func japaneseTextIsJapanese() {
        #expect(ContentLanguage.detect("今日は木桶の仕込みについて話を聞いた。") == .japanese)
    }

    @Test func englishTextIsEnglish() {
        #expect(ContentLanguage.detect("The committee approved the adaptation plan last week.") == .english)
    }

    @Test func japaneseWithEnglishTermsAndURLsStaysJapanese() {
        let source = """
        IFRS S2 と TCFD の physical risk の整理。根拠は https://example.com/a-very-long-report-name.pdf と
        sample_note#3。シナリオ分析は commensurate でよい。
        """
        #expect(ContentLanguage.detect(source) == .japanese)
    }

    @Test func englishWithAFewJapaneseWordsStaysEnglish() {
        let source = "We visited the brewery to learn about kioke (木桶) barrels and how the soy sauce is aged for two years."
        #expect(ContentLanguage.detect(source) == .english)
    }

    @Test func textWithoutLettersHasNoLanguage() {
        #expect(ContentLanguage.detect("") == nil)
        #expect(ContentLanguage.detect("2026-12-19 12:00 / 3.14 %") == nil)
        #expect(ContentLanguage.detect("https://example.com/only-a-link") == nil)
    }
}
