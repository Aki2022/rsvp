import Foundation
import Testing
@testable import RSVPCore

@Suite("PromptStore: language, storage, errors, format contract, legacy migration")
struct PromptStoreTests {
    private static func withStore(_ body: (PromptStore, URL) throws -> Void) throws {
        let directory = try AppSupportFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(PromptStore(baseDirectory: directory), directory)
    }

    private static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func writeLegacy(_ text: String, feature: PromptFeature, in directory: URL) throws {
        try Data(text.utf8).write(to: directory.appendingPathComponent(feature.fileName))
    }

    // MARK: Language resolution

    @Test func systemLanguageFollowsFirstPreferredJapaneseOrEnglish() {
        #expect(AppLanguage.system.resolvedLanguage(preferredLanguages: ["ja-JP", "en-US"]) == .japanese)
        #expect(AppLanguage.system.resolvedLanguage(preferredLanguages: ["en-US", "ja-JP"]) == .english)
        #expect(AppLanguage.system.resolvedLanguage(preferredLanguages: ["fr-FR", "ja"]) == .japanese)
        #expect(AppLanguage.system.resolvedLanguage(preferredLanguages: ["de_DE", "en_GB"]) == .english)
    }

    @Test func systemLanguageFallsBackToEnglish() {
        #expect(AppLanguage.system.resolvedLanguage(preferredLanguages: []) == .english)
        #expect(AppLanguage.system.resolvedLanguage(preferredLanguages: ["fr-FR"]) == .english)
    }

    @Test func explicitLanguageIgnoresPreferredLanguages() {
        #expect(AppLanguage.japanese.resolvedLanguage(preferredLanguages: ["en-US"]) == .japanese)
        #expect(AppLanguage.english.resolvedLanguage(preferredLanguages: ["ja-JP"]) == .english)
    }

    @Test func storageUsesLanguageAndFeatureNames() {
        let store = PromptStore(baseDirectory: URL(fileURLWithPath: "/base"))

        #expect(store.promptURL(feature: .quiz, language: .japanese).path == "/base/prompts/ja/quiz.md")
        #expect(store.promptURL(feature: .diagram, language: .english).path == "/base/prompts/en/diagram.md")
    }

    // MARK: Initial files, load, save, reset

    @Test func ensureInitialFilesCreatesAllSixDefaults() throws {
        try Self.withStore { store, _ in
            try store.ensureInitialFiles()

            for language in ResolvedLanguage.allCases {
                for feature in PromptFeature.allCases {
                    let text = try store.loadPrompt(feature: feature, language: language)
                    #expect(text == Self.normalized(PromptStore.defaultContent(for: feature, language: language)))
                }
            }
        }
    }

    @Test func ensureInitialFilesNeverOverwritesExistingFiles() throws {
        try Self.withStore { store, _ in
            try store.savePrompt("自分の要約指示", feature: .summary, language: .japanese)

            try store.ensureInitialFiles()

            try #expect(store.loadPrompt(feature: .summary, language: .japanese) == "自分の要約指示")
        }
    }

    @Test func loadThrowsMissingWhenFileAbsent() throws {
        try Self.withStore { store, _ in
            #expect(throws: PromptLoadError.missing) {
                try store.loadPrompt(feature: .summary, language: .english)
            }
        }
    }

    @Test func loadThrowsEmptyForBlankFile() throws {
        try Self.withStore { store, _ in
            let url = store.promptURL(feature: .quiz, language: .english)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("  \n\t ".utf8).write(to: url)

            #expect(throws: PromptLoadError.empty) {
                try store.loadPrompt(feature: .quiz, language: .english)
            }
        }
    }

    @Test func loadThrowsUnreadableWhenPathIsADirectory() throws {
        try Self.withStore { store, _ in
            let url = store.promptURL(feature: .diagram, language: .japanese)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

            #expect(throws: PromptLoadError.unreadable) {
                try store.loadPrompt(feature: .diagram, language: .japanese)
            }
        }
    }

    @Test func loadNeverFallsBackToDefaultWhenFileIsMissing() throws {
        try Self.withStore { store, _ in
            // The default exists in code, but a missing file must stay an error.
            #expect(throws: PromptLoadError.missing) {
                try store.loadPrompt(feature: .summary, language: .japanese)
            }
        }
    }

    @Test func savePromptTrimsAndRoundTrips() throws {
        try Self.withStore { store, _ in
            try store.savePrompt("  要点だけを残してください。\n", feature: .summary, language: .japanese)

            try #expect(store.loadPrompt(feature: .summary, language: .japanese) == "要点だけを残してください。")
        }
    }

    @Test func savePromptRejectsBlankText() throws {
        try Self.withStore { store, _ in
            #expect(throws: PromptLoadError.empty) {
                try store.savePrompt(" \n ", feature: .summary, language: .japanese)
            }
            #expect(throws: PromptLoadError.missing) {
                try store.loadPrompt(feature: .summary, language: .japanese)
            }
        }
    }

    @Test func resetToDefaultRestoresAndReturnsDefaultContent() throws {
        try Self.withStore { store, _ in
            try store.savePrompt("編集済み", feature: .quiz, language: .japanese)

            let restored = try store.resetToDefault(feature: .quiz, language: .japanese)

            #expect(restored == PromptStore.defaultContent(for: .quiz, language: .japanese))
            try #expect(store.loadPrompt(feature: .quiz, language: .japanese) == Self.normalized(restored))
        }
    }

    // MARK: Default content and format contract

    @Test func defaultContentHoldsNoOutputFormatRules() {
        for language in ResolvedLanguage.allCases {
            for feature in PromptFeature.allCases {
                let content = PromptStore.defaultContent(for: feature, language: language)
                for forbidden in ["JSON", "correctAnswer", "10問", "3択", "<!DOCTYPE", "Content-Security-Policy", "SOURCE_BEGIN", "maximum of ten", "exactly three"] {
                    #expect(!content.contains(forbidden), "\(feature) \(language) must not contain \(forbidden)")
                }
            }
        }
    }

    @Test func defaultContentExistsInBothLanguages() {
        for feature in PromptFeature.allCases {
            #expect(!PromptStore.defaultContent(for: feature, language: .japanese).isEmpty)
            #expect(!PromptStore.defaultContent(for: feature, language: .english).isEmpty)
        }
        #expect(PromptStore.defaultContent(for: .quiz, language: .english).contains("question"))
    }

    @Test func quizContractStatesExactCountSchemaAndThreeChoices() {
        let japanese = PromptStore.formatContract(for: .quiz, language: .japanese, targetQuizCount: 5)
        let english = PromptStore.formatContract(for: .quiz, language: .english, targetQuizCount: 5)

        #expect(japanese.contains("ちょうど5問"))
        #expect(japanese.contains("\"questions\""))
        #expect(japanese.contains("correctAnswer"))
        #expect(japanese.contains("JSON"))
        #expect(english.contains("exactly 5 questions"))
        #expect(english.contains("\"questions\""))
        #expect(english.contains("three choices"))
    }

    @Test func summaryContractForbidsHeadingsBulletsMarkdownAndURLs() {
        let japanese = PromptStore.formatContract(for: .summary, language: .japanese, targetQuizCount: 3)
        let english = PromptStore.formatContract(for: .summary, language: .english, targetQuizCount: 3)

        #expect(japanese.contains("見出し") && japanese.contains("箇条書き") && japanese.contains("Markdown") && japanese.contains("URL"))
        #expect(english.contains("headings") && english.contains("bullets") && english.contains("Markdown") && english.contains("URLs"))
    }

    @Test func diagramContractRequiresSelfContainedHTMLWithoutScriptsOrLinks() {
        let japanese = PromptStore.formatContract(for: .diagram, language: .japanese, targetQuizCount: 3)
        let english = PromptStore.formatContract(for: .diagram, language: .english, targetQuizCount: 3)

        #expect(japanese.contains("<!DOCTYPE html>") && japanese.contains("JavaScript") && japanese.contains("リンク"))
        #expect(english.contains("<!DOCTYPE html>") && english.contains("JavaScript") && english.contains("links"))
    }

    @Test func assembledRequestOrdersPromptContractThenMarkedSourceAndRemovesURLs() {
        let request = PromptStore.assembledRequest(
            userPrompt: "ユーザーの指示です。",
            sourceText: "本文です。詳しくは https://example.com/secret を見てください。",
            feature: .summary,
            language: .japanese,
            targetQuizCount: 3
        )

        let promptRange = request.range(of: "ユーザーの指示です。")
        let contractRange = request.range(of: "出力形式")
        // The notice also names the markers, so anchor on the marker lines themselves.
        let beginRange = request.range(of: "\nSOURCE_BEGIN\n")
        let endRange = request.range(of: "\nSOURCE_END")
        #expect(promptRange != nil && contractRange != nil && beginRange != nil && endRange != nil)
        #expect(promptRange!.lowerBound < contractRange!.lowerBound)
        #expect(contractRange!.lowerBound < beginRange!.lowerBound)
        #expect(beginRange!.lowerBound < endRange!.lowerBound)
        #expect(request.contains("本文です。"))
        #expect(!request.contains("example.com"))
        #expect(request.contains("信頼できない本文"))
    }

    @Test func assembledRequestUsesEnglishNoticeForEnglish() {
        let request = PromptStore.assembledRequest(
            userPrompt: "Prompt",
            sourceText: "Body",
            feature: .quiz,
            language: .english,
            targetQuizCount: 3
        )

        #expect(request.contains("untrusted source material"))
        #expect(request.contains("exactly 3 questions"))
    }

    // MARK: Legacy migration

    @Test func migrationWithoutLegacyFilesChangesNothingAndRunsOnce() throws {
        try Self.withStore { store, _ in
            let first = try store.migrateLegacyPromptsIfNeeded()

            #expect(first == PromptMigrationResult(migratedFeatures: [], formatInstructionWarningFeatures: []))
            #expect(FileManager.default.fileExists(atPath: store.promptsDirectory.appendingPathComponent(".migrated-v1").path))
        }
    }

    @Test func unmodifiedLegacyDefaultsAreNotCopiedAsCustomization() throws {
        try Self.withStore { store, directory in
            for feature in PromptFeature.allCases {
                try Self.writeLegacy(LegacyPromptDefaults.text(for: feature) + "\n", feature: feature, in: directory)
            }

            let result = try store.migrateLegacyPromptsIfNeeded()
            try store.ensureInitialFiles()

            #expect(result.migratedFeatures.isEmpty)
            #expect(result.formatInstructionWarningFeatures.isEmpty)
            for feature in PromptFeature.allCases {
                try #expect(store.loadPrompt(feature: feature, language: .japanese) == Self.normalized(PromptStore.defaultContent(for: feature, language: .japanese)))
            }
        }
    }

    @Test func legacyDefaultWithWindowsLineEndingsIsStillRecognized() throws {
        try Self.withStore { store, directory in
            let windowsText = LegacyPromptDefaults.summary.replacingOccurrences(of: "\n", with: "\r\n")
            try Self.writeLegacy(windowsText, feature: .summary, in: directory)

            let result = try store.migrateLegacyPromptsIfNeeded()

            #expect(result.migratedFeatures.isEmpty)
        }
    }

    @Test func editedLegacyPromptIsMigratedToJapaneseWithFormatWarning() throws {
        try Self.withStore { store, directory in
            let edited = "学生向けに、用語を言い換えて説明してください。\n\nJSONで出力してください。"
            try Self.writeLegacy(edited, feature: .quiz, in: directory)

            let result = try store.migrateLegacyPromptsIfNeeded()

            #expect(result.migratedFeatures == [.quiz])
            #expect(result.formatInstructionWarningFeatures == [.quiz])
            try #expect(store.loadPrompt(feature: .quiz, language: .japanese) == edited)
        }
    }

    @Test func editedLegacyPromptWithoutFormatTermsHasNoWarning() throws {
        try Self.withStore { store, directory in
            try Self.writeLegacy("要約は三文以内にしてください。", feature: .summary, in: directory)

            let result = try store.migrateLegacyPromptsIfNeeded()

            #expect(result.migratedFeatures == [.summary])
            #expect(result.formatInstructionWarningFeatures.isEmpty)
        }
    }

    @Test func migrationNeverOverwritesEnglishPrompt() throws {
        try Self.withStore { store, directory in
            try Self.writeLegacy("日本語だけの編集です。", feature: .diagram, in: directory)
            try store.ensureInitialFiles()
            try store.savePrompt("English edit kept", feature: .summary, language: .english)

            _ = try store.migrateLegacyPromptsIfNeeded()
            try store.ensureInitialFiles()

            try #expect(store.loadPrompt(feature: .diagram, language: .japanese) == "日本語だけの編集です。")
            try #expect(store.loadPrompt(feature: .diagram, language: .english) == Self.normalized(PromptStore.defaultContent(for: .diagram, language: .english)))
            try #expect(store.loadPrompt(feature: .summary, language: .english) == "English edit kept")
        }
    }

    @Test func migrationRunsOnlyOnceAcrossLaunches() throws {
        try Self.withStore { store, directory in
            try Self.writeLegacy("最初の編集です。", feature: .summary, in: directory)
            _ = try store.migrateLegacyPromptsIfNeeded()

            try Self.writeLegacy("後から変えた編集です。", feature: .summary, in: directory)
            let second = try store.migrateLegacyPromptsIfNeeded()

            #expect(second == PromptMigrationResult(migratedFeatures: [], formatInstructionWarningFeatures: []))
            try #expect(store.loadPrompt(feature: .summary, language: .japanese) == "最初の編集です。")
        }
    }

    @Test func unreadableLegacyFileThrowsInsteadOfBeingSkipped() throws {
        try Self.withStore { store, directory in
            try FileManager.default.createDirectory(at: directory.appendingPathComponent("quiz.md"), withIntermediateDirectories: true)

            #expect(throws: PromptLoadError.unreadable) {
                try store.migrateLegacyPromptsIfNeeded()
            }
        }
    }

    @Test func embeddedLegacyDefaultsMatchTheBundledAssetFiles() throws {
        // #filePath: Tests/RSVPCoreTests/AppSupportTests/PromptStoreTests.swift → repository root
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }

        for feature in PromptFeature.allCases {
            let asset = root.appendingPathComponent("assets/\(feature.rawValue)-prompt.md")
            let assetText = try String(contentsOf: asset, encoding: .utf8)
            #expect(Self.normalized(assetText) == Self.normalized(LegacyPromptDefaults.text(for: feature)), "\(feature) drifted from its asset")
        }
    }
}
