import RSVPCore
import XCTest
@testable import RSVPClipboard

/// Findings of the automated Accessibility-driven UI run (WS Phase 1, ISSUE-10): what VoiceOver is given
/// for the Reader readouts, the font-size slider and the History table, and the History speed units.
@MainActor
final class UXSmokeFindingsTests: XCTestCase {
    private func value(_ key: String, _ language: ResolvedLanguage) -> String {
        SettingsPresentation.bundle(for: language).localizedString(forKey: key, value: "MISSING", table: nil)
    }

    // MARK: Reader readouts carry their values, not only a label

    func testReaderSpeedAccessibilityValueSpellsOutTheCurrentSpeed() {
        let (viewModel, _) = makeViewModel(chunks: ["あ", "い"], wordsPerMinute: 300)
        viewModel.localizedBundle = SettingsPresentation.bundle(for: .english)
        XCTAssertEqual(viewModel.speedAccessibilityValue, "300 words per minute")

        viewModel.handleKeyCode(126, isARepeat: false) // up: +25
        XCTAssertEqual(viewModel.speedAccessibilityValue, "325 words per minute")

        viewModel.localizedBundle = SettingsPresentation.bundle(for: .japanese)
        XCTAssertEqual(viewModel.speedAccessibilityValue, "毎分 325 語")
    }

    func testReaderProgressAccessibilityValueIsTheProgressText() {
        let (viewModel, clock) = makeViewModel(chunks: ["あ", "い", "う"])
        XCTAssertFalse(viewModel.progressAccessibilityValue.isEmpty)
        XCTAssertEqual(viewModel.progressAccessibilityValue, viewModel.progressText)

        viewModel.start()
        clock.advance(by: 0.25)
        XCTAssertEqual(viewModel.progressAccessibilityValue, viewModel.progressText)
        XCTAssertTrue(viewModel.progressAccessibilityValue.contains(" / "))
    }

    func testReaderReadoutLabelsExistInBothLanguages() {
        for language in ResolvedLanguage.allCases {
            for key in ["reader.a11y.speed", "reader.a11y.progress", "reader.a11y.speed.value"] {
                XCTAssertNotEqual(value(key, language), "MISSING", "\(key) \(language)")
            }
        }
    }

    // MARK: Font-size slider

    func testFontSizeTextIsTheSizeInPoints() {
        XCTAssertEqual(SettingsPresentation.fontSizeText(128), "128 pt")
        XCTAssertEqual(SettingsPresentation.fontSizeText(48.0), "48 pt")
        XCTAssertEqual(SettingsPresentation.fontSizeText(72.9), "72 pt", "the slider moves in whole points")
    }

    // MARK: History table columns

    func testEveryHistoryColumnHasATitleInBothLanguages() {
        XCTAssertEqual(HistoryColumn.allCases.count, 7)
        for column in HistoryColumn.allCases {
            for language in ResolvedLanguage.allCases {
                XCTAssertNotEqual(value(column.titleKey, language), "MISSING", "\(column) \(language)")
                XCTAssertEqual(
                    column.title(in: SettingsPresentation.bundle(for: language)),
                    value(column.titleKey, language),
                    "the header and the accessibility label read the same title"
                )
            }
        }
        XCTAssertEqual(Set(HistoryColumn.allCases.map(\.titleKey)).count, 7, "one title per column")
    }

    func testHistoryRowTextFollowsTheColumns() {
        let session = ReadingSession(
            finishedAt: Date(timeIntervalSince1970: 1_800_000_000),
            characterCount: 500,
            wordsPerMinute: 350,
            readingSeconds: 80,
            skippedCharacterCount: 10,
            quizAttempts: [QuizAttempt(correctCount: 2, questionCount: 3)]
        )
        let row = HistoryRow(id: 0, session: session)
        let locale = Locale(identifier: "en_US")
        XCTAssertEqual(row.text(for: .characters, locale: locale), "500")
        XCTAssertEqual(row.text(for: .wordsPerMinute, locale: locale), "350")
        XCTAssertEqual(row.text(for: .effective, locale: locale), "368") // (500 - 10) / 80 s * 60
        XCTAssertEqual(row.text(for: .readingSeconds, locale: locale), "80")
        XCTAssertEqual(row.text(for: .skipped, locale: locale), "10")
        XCTAssertEqual(row.text(for: .quiz, locale: locale), "2 / 3")
        XCTAssertFalse(row.text(for: .finishedAt, locale: locale).isEmpty)
        XCTAssertNotEqual(
            row.text(for: .finishedAt, locale: locale),
            row.text(for: .finishedAt, locale: Locale(identifier: "ja_JP")),
            "the date follows the in-app language"
        )

        let empty = HistoryRow(id: 1, session: ReadingSession(
            finishedAt: Date(), characterCount: 3, wordsPerMinute: 300, readingSeconds: 0,
            skippedCharacterCount: 0, quizAttempts: []
        ))
        XCTAssertEqual(empty.text(for: .effective, locale: locale), "—")
        XCTAssertEqual(empty.text(for: .quiz, locale: locale), "—")
    }

    // MARK: History speed units

    /// `ReadingSession` stores no language and no word count, so a words-per-minute figure for English text
    /// cannot be derived. The unit must therefore be explicit and the help must say WPM is not comparable.
    func testEffectiveSpeedUnitIsExplicitAndTheHelpExplainsWhyItIsNotWPM() {
        XCTAssertTrue(value("history.summary.effectiveSpeed", .english).contains("characters/min"))
        XCTAssertTrue(value("history.table.effective", .english).contains("characters/min"))
        XCTAssertTrue(value("history.chart.effective", .english).contains("characters/min"))

        for language in ResolvedLanguage.allCases {
            let help = value("history.summary.effectiveSpeed.help", language)
            XCTAssertNotEqual(help, "MISSING", "\(language)")
            XCTAssertTrue(help.contains("WPM"), "\(language): relates the figure to the WPM setting")
        }
    }
}
