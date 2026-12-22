import AppKit
import Carbon
import Foundation
import RSVPCore
import XCTest
@testable import RSVPClipboard

private struct FakeLoginItemError: Error, Equatable {}

/// Stands in for `SMAppService.mainApp`, so the manager's logic runs without registering anything.
@MainActor
private final class FakeLoginItemService: LoginItemService {
    var status: LoginItemStatus = .notRegistered
    var registerError: Error?
    var unregisterError: Error?
    private(set) var registerCalls = 0
    private(set) var unregisterCalls = 0

    func register() throws {
        registerCalls += 1
        if let registerError { throw registerError }
        status = .enabled
    }

    func unregister() throws {
        unregisterCalls += 1
        if let unregisterError { throw unregisterError }
        status = .notRegistered
    }
}

/// A `LoginItemControlling` double whose toggle can be made to fail.
@MainActor
private final class FakeLoginItemControl: LoginItemControlling {
    var isEnabled = false
    var requiresApproval = false
    var failNextToggle = false

    func setEnabled(_ enabled: Bool) throws {
        if failNextToggle {
            failNextToggle = false
            throw FakeLoginItemError()
        }
        isEnabled = enabled
    }
}

@MainActor
final class SettingsTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var baseDirectory: URL!

    override func setUp() {
        super.setUp()
        suiteName = "rsvp.settings-tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        baseDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rsvp-settings-tests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: baseDirectory)
        super.tearDown()
    }

    // MARK: - SettingsStore: defaults and persistence

    func testFreshStoreHasTheSpecifiedDefaults() {
        let store = SettingsStore(defaults: defaults)

        XCTAssertFalse(store.speechEnabled)
        XCTAssertEqual(store.initialWPM, 300)
        XCTAssertEqual(store.fontSize, 128)
        XCTAssertEqual(store.theme, .system)
        XCTAssertEqual(store.hotkeyKeyCode, GlobalHotkeyManager.defaultKeyCode)
        XCTAssertEqual(store.hotkeyKeyCode, 15)
        XCTAssertEqual(store.hotkeyModifiers, UInt32(controlKey | optionKey))
        XCTAssertEqual(store.appLanguage, .system)
        XCTAssertEqual(store.selectedProvider, .appleFoundationModels)
        XCTAssertTrue(store.cloudModelEnabled)
        XCTAssertFalse(store.cloudConsentGranted)
        XCTAssertEqual(store.claudeCLIPath, "")
        XCTAssertEqual(store.codexCLIPath, "")
        XCTAssertTrue(store.readOnOpen)
        XCTAssertFalse(store.onboardingCompleted)
        XCTAssertFalse(store.promptMigrationNoticeShown)
    }

    func testEveryValueSurvivesANewStoreOnTheSameDefaults() {
        let store = SettingsStore(defaults: defaults)
        store.speechEnabled = true
        store.initialWPM = 450
        store.fontSize = 72
        store.theme = .dark
        store.hotkeyKeyCode = 17
        store.hotkeyModifiers = UInt32(cmdKey | shiftKey)
        store.appLanguage = .english
        store.selectedProvider = .codex
        store.cloudModelEnabled = false
        store.cloudConsentGranted = true
        store.claudeCLIPath = "/opt/tools/claude"
        store.codexCLIPath = "/opt/tools/codex"
        store.readOnOpen = false
        store.onboardingCompleted = true
        store.promptMigrationNoticeShown = true

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertTrue(reloaded.speechEnabled)
        XCTAssertEqual(reloaded.initialWPM, 450)
        XCTAssertEqual(reloaded.fontSize, 72)
        XCTAssertEqual(reloaded.theme, .dark)
        XCTAssertEqual(reloaded.hotkeyKeyCode, 17)
        XCTAssertEqual(reloaded.hotkeyModifiers, UInt32(cmdKey | shiftKey))
        XCTAssertEqual(reloaded.appLanguage, .english)
        XCTAssertEqual(reloaded.selectedProvider, .codex)
        XCTAssertFalse(reloaded.cloudModelEnabled)
        XCTAssertTrue(reloaded.cloudConsentGranted)
        XCTAssertEqual(reloaded.claudeCLIPath, "/opt/tools/claude")
        XCTAssertEqual(reloaded.codexCLIPath, "/opt/tools/codex")
        XCTAssertFalse(reloaded.readOnOpen)
        XCTAssertTrue(reloaded.onboardingCompleted)
        XCTAssertTrue(reloaded.promptMigrationNoticeShown)
    }

    func testStoredValuesAreKeptInUserDefaultsUnderNamespacedKeys() {
        let store = SettingsStore(defaults: defaults)
        store.initialWPM = 500
        XCTAssertEqual(defaults.integer(forKey: SettingsStore.Key.initialWPM.rawValue), 500)
        XCTAssertTrue(SettingsStore.Key.initialWPM.rawValue.hasPrefix("rsvp.settings."))
    }

    // MARK: - SettingsStore: clamping

    func testInitialWPMIsClampedToTheSupportedRangeWhenSet() {
        let store = SettingsStore(defaults: defaults)

        store.initialWPM = 5000
        XCTAssertEqual(store.initialWPM, 1200)
        XCTAssertEqual(defaults.integer(forKey: SettingsStore.Key.initialWPM.rawValue), 1200)

        store.initialWPM = 1
        XCTAssertEqual(store.initialWPM, 30)
        XCTAssertEqual(defaults.integer(forKey: SettingsStore.Key.initialWPM.rawValue), 30)
    }

    func testOutOfRangeStoredWPMIsClampedOnLoad() {
        defaults.set(99_999, forKey: SettingsStore.Key.initialWPM.rawValue)
        XCTAssertEqual(SettingsStore(defaults: defaults).initialWPM, 1200)

        defaults.set(0, forKey: SettingsStore.Key.initialWPM.rawValue)
        XCTAssertEqual(SettingsStore(defaults: defaults).initialWPM, 30)
    }

    func testFontSizeIsClampedToTheSupportedRangeWhenSet() {
        let store = SettingsStore(defaults: defaults)

        store.fontSize = 4
        XCTAssertEqual(store.fontSize, 24)
        store.fontSize = 500
        XCTAssertEqual(store.fontSize, 128)
        store.fontSize = 60
        XCTAssertEqual(store.fontSize, 60)
    }

    func testOutOfRangeStoredFontSizeIsClampedOnLoad() {
        defaults.set(10.0, forKey: SettingsStore.Key.fontSize.rawValue)
        XCTAssertEqual(SettingsStore(defaults: defaults).fontSize, 24)

        defaults.set(900.0, forKey: SettingsStore.Key.fontSize.rawValue)
        XCTAssertEqual(SettingsStore(defaults: defaults).fontSize, 128)
    }

    func testUnknownStoredEnumValuesFallBackToTheDefaults() {
        defaults.set("neon", forKey: SettingsStore.Key.theme.rawValue)
        defaults.set("klingon", forKey: SettingsStore.Key.appLanguage.rawValue)
        defaults.set("gemini", forKey: SettingsStore.Key.selectedProvider.rawValue)

        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.theme, .system)
        XCTAssertEqual(store.appLanguage, .system)
        XCTAssertEqual(store.selectedProvider, .appleFoundationModels)
    }

    func testReaderAppearanceFollowsThemeAndFontSize() {
        let store = SettingsStore(defaults: defaults)
        store.theme = .light
        store.fontSize = 96

        XCTAssertEqual(store.readerAppearance, ReaderAppearance(theme: .light, maximumFontSize: 96))
    }

    // MARK: - SettingsStore: language and locale

    func testSystemLanguageWithJapanesePreferenceResolvesToJapanese() {
        let store = SettingsStore(defaults: defaults)
        store.appLanguage = .system

        XCTAssertEqual(store.resolvedLanguage(preferredLanguages: ["ja-JP"]), .japanese)
    }

    func testSystemLanguageWithEnglishPreferenceResolvesToEnglish() {
        let store = SettingsStore(defaults: defaults)
        store.appLanguage = .system

        XCTAssertEqual(store.resolvedLanguage(preferredLanguages: ["en-US"]), .english)
    }

    func testLocaleFollowsTheResolvedLanguage() {
        let store = SettingsStore(defaults: defaults)
        store.appLanguage = .japanese
        XCTAssertEqual(store.locale.identifier, "ja")
        store.appLanguage = .english
        XCTAssertEqual(store.locale.identifier, "en")
    }

    func testSystemLanguageFallsBackToEnglishForUnsupportedPreference() {
        let store = SettingsStore(defaults: defaults)
        store.appLanguage = .system

        XCTAssertEqual(store.resolvedLanguage(preferredLanguages: ["fr-FR"]), .english)
    }

    func testSystemLanguageUsesTheFirstSupportedPreference() {
        let store = SettingsStore(defaults: defaults)
        store.appLanguage = .system

        XCTAssertEqual(store.resolvedLanguage(preferredLanguages: ["fr-FR", "ja-JP", "en-US"]), .japanese)
    }

    func testExplicitJapaneseIgnoresTheSystemLanguage() {
        let store = SettingsStore(defaults: defaults)
        store.appLanguage = .japanese

        XCTAssertEqual(store.resolvedLanguage(preferredLanguages: ["en-US"]), .japanese)
        XCTAssertEqual(store.locale.identifier, "ja")
    }

    func testExplicitEnglishIgnoresTheSystemLanguage() {
        let store = SettingsStore(defaults: defaults)
        store.appLanguage = .english

        XCTAssertEqual(store.resolvedLanguage(preferredLanguages: ["ja-JP"]), .english)
        XCTAssertEqual(store.locale.identifier, "en")
    }

    // MARK: - Localization resources

    func testSettingsWindowTitleIsLookedUpInTheRequestedLanguage() {
        XCTAssertEqual(
            String(localized: "settings.window.title", bundle: SettingsPresentation.bundle(for: .japanese)),
            "設定"
        )
        XCTAssertEqual(
            String(localized: "settings.window.title", bundle: SettingsPresentation.bundle(for: .english)),
            "Settings"
        )
    }

    func testCompiledBundleResolvesSettingsStringsPerLanguage() throws {
        let bundle = Bundle(for: SettingsStore.self)
        let japanese = try XCTUnwrap(bundle.path(forResource: "ja", ofType: "lproj").flatMap(Bundle.init(path:)))
        let english = try XCTUnwrap(bundle.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))

        XCTAssertEqual(japanese.localizedString(forKey: "settings.tab.reading", value: "MISSING", table: nil), "読む")
        XCTAssertEqual(english.localizedString(forKey: "settings.tab.reading", value: "MISSING", table: nil), "Reading")
        XCTAssertNotEqual(english.localizedString(forKey: "ai.error.generic", value: "MISSING", table: nil), "MISSING")
    }

    /// Every literal key the Settings sources use must exist in the catalog with both languages.
    /// The scan must find keys, otherwise an empty scan would pass without checking anything.
    func testEveryLocalizationKeyUsedBySettingsSourcesExistsInBothLanguages() throws {
        let appRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // RSVPApp
        let settingsDirectory = appRoot.appendingPathComponent("Sources/Settings", isDirectory: true)
        let catalogURL = appRoot.appendingPathComponent("Sources/Resources/Localizable.xcstrings")

        let sources = try FileManager.default.contentsOfDirectory(at: settingsDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThanOrEqual(sources.count, 6)

        let pattern = try NSRegularExpression(
            pattern: #""((?:settings|prompt|ai|about|history|common|menu|notice|reader)\.[A-Za-z0-9_.]+)"#
        )
        var referenced = Set<String>()
        for source in sources {
            let text = try String(contentsOf: source, encoding: .utf8)
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let range = Range(match.range(at: 1), in: text) {
                    referenced.insert(String(text[range]))
                }
            }
        }
        XCTAssertGreaterThan(referenced.count, 50, "the scan found too few keys to mean anything")

        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [String: Any]
        let strings = try XCTUnwrap(catalog?["strings"] as? [String: Any])
        for key in referenced.sorted() {
            guard let entry = strings[key] as? [String: Any],
                  let localizations = entry["localizations"] as? [String: Any]
            else {
                XCTFail("catalog has no entry for \(key)")
                continue
            }
            for language in ["ja", "en"] {
                let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                let value = unit?["value"] as? String ?? ""
                XCTAssertFalse(value.isEmpty, "\(key) has no \(language) text")
            }
        }
    }

    func testEveryAIErrorCategoryHasAMessageKeyInTheCatalog() throws {
        let categories: [AIError] = [
            .contentRestricted,
            .contextExceeded,
            .unsupportedLanguage,
            .rateLimited(resetAt: nil),
            .networkOrTimeout,
            .cliOrAuth(detail: "detail", safeDiagnostic: nil),
            .other("other"),
        ]
        let keys = categories.map(SettingsPresentation.aiErrorKey)
        XCTAssertEqual(Set(keys), [
            "ai.error.contentRestricted",
            "ai.error.contextExceeded",
            "ai.error.unsupportedLanguage",
            "ai.error.rateLimited",
            "ai.error.networkOrTimeout",
            "ai.error.generic",
        ])

        let bundle = Bundle(for: SettingsStore.self)
        let english = try XCTUnwrap(bundle.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        for key in Set(keys) {
            XCTAssertNotEqual(english.localizedString(forKey: key, value: "MISSING", table: nil), "MISSING", key)
        }
    }

    // MARK: - PromptEditorModel

    private func makeStore() -> PromptStore {
        PromptStore(baseDirectory: baseDirectory)
    }

    private func writePrompt(_ text: String, feature: PromptFeature, language: ResolvedLanguage) throws {
        let store = makeStore()
        let url = store.promptURL(feature: feature, language: language)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func writeRawPrompt(_ data: Data, feature: PromptFeature, language: ResolvedLanguage) throws {
        let store = makeStore()
        let url = store.promptURL(feature: feature, language: language)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func makeModel(
        migration: PromptMigrationResult? = nil,
        language: ResolvedLanguage = .japanese,
        feature: PromptFeature = .summary
    ) -> PromptEditorModel {
        PromptEditorModel(
            store: makeStore(),
            settings: SettingsStore(defaults: defaults),
            migration: migration,
            language: language,
            feature: feature
        )
    }

    private var trimmedDefault: String {
        PromptStore.defaultContent(for: .summary, language: .japanese)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testValidPromptIsLoadedIntoTheDraft() throws {
        try writePrompt("  要点だけを残してください。\n", feature: .summary, language: .japanese)

        let model = makeModel()

        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(model.draft, "要点だけを残してください。")
        XCTAssertTrue(model.canSave)
    }

    func testMissingPromptShowsAnErrorAndNeverLoadsTheDefault() {
        let model = makeModel()

        XCTAssertEqual(model.state, .failed(.missing))
        XCTAssertEqual(model.draft, "", "the editor must not be filled with the default")
        XCTAssertFalse(model.draft.contains(trimmedDefault))
        XCTAssertFalse(model.canSave)
    }

    func testEmptyPromptShowsAnErrorAndNeverLoadsTheDefault() throws {
        try writePrompt("  \n\t  \n", feature: .summary, language: .japanese)

        let model = makeModel()

        XCTAssertEqual(model.state, .failed(.empty))
        XCTAssertEqual(model.draft, "")
        XCTAssertFalse(model.canSave)
    }

    func testUnreadablePromptShowsAnErrorAndNeverLoadsTheDefault() throws {
        try writeRawPrompt(Data([0xFF, 0xFE, 0xFD, 0x00]), feature: .summary, language: .japanese)

        let model = makeModel()

        XCTAssertEqual(model.state, .failed(.unreadable))
        XCTAssertEqual(model.draft, "")
    }

    func testSavingAnEditPersistsItAndReloadsIt() throws {
        let model = makeModel()
        model.reload()
        XCTAssertEqual(model.state, .failed(.missing))

        model.resetToDefault()
        XCTAssertEqual(model.state, .loaded)
        model.draft = "短い指示に書き換えました。"

        XCTAssertTrue(model.save())
        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(model.draft, "短い指示に書き換えました。")
        XCTAssertEqual(
            try makeStore().loadPrompt(feature: .summary, language: .japanese),
            "短い指示に書き換えました。"
        )
    }

    func testBlankEditIsRefusedAndTheStoredPromptIsKept() throws {
        try writePrompt("保存済みの指示", feature: .summary, language: .japanese)
        let model = makeModel()

        model.draft = "   \n  "
        XCTAssertFalse(model.canSave)
        XCTAssertFalse(model.save())
        XCTAssertEqual(try makeStore().loadPrompt(feature: .summary, language: .japanese), "保存済みの指示")
    }

    func testResetToDefaultReplacesCustomTextWithTheDefault() throws {
        try writePrompt("独自の指示", feature: .summary, language: .japanese)
        let model = makeModel()
        XCTAssertEqual(model.draft, "独自の指示")

        model.resetToDefault()

        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(model.draft, trimmedDefault)
    }

    func testResetToDefaultRecoversFromAMissingPrompt() {
        let model = makeModel()
        XCTAssertEqual(model.state, .failed(.missing))

        model.resetToDefault()

        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(model.draft, trimmedDefault)
    }

    func testSelectingAnotherLanguageLoadsOnlyThatLanguagesFile() throws {
        try writePrompt("日本語の要約指示", feature: .summary, language: .japanese)
        try writePrompt("English quiz prompt", feature: .quiz, language: .english)
        let model = makeModel()

        model.select(language: .english, feature: .quiz)

        XCTAssertEqual(model.language, .english)
        XCTAssertEqual(model.feature, .quiz)
        XCTAssertEqual(model.draft, "English quiz prompt")
        XCTAssertFalse(model.draft.contains("日本語"))
    }

    // MARK: - Migration notice

    func testMigrationNoticeShowsWhileWarningsExistAndUntilDismissed() {
        let settings = SettingsStore(defaults: defaults)
        let migration = PromptMigrationResult(
            migratedFeatures: [.summary],
            formatInstructionWarningFeatures: [.summary]
        )
        let model = PromptEditorModel(store: makeStore(), settings: settings, migration: migration)

        XCTAssertTrue(model.showsMigrationNotice)
        XCTAssertEqual(model.migrationWarningFeatures, [.summary])

        model.dismissMigrationNotice()

        XCTAssertFalse(model.showsMigrationNotice)
        XCTAssertTrue(settings.promptMigrationNoticeShown)
    }

    func testMigrationNoticeStaysDismissedAcrossLaunches() {
        let migration = PromptMigrationResult(
            migratedFeatures: [.quiz],
            formatInstructionWarningFeatures: [.quiz]
        )
        makeModel(migration: migration).dismissMigrationNotice()

        let nextLaunch = PromptEditorModel(
            store: makeStore(),
            settings: SettingsStore(defaults: defaults),
            migration: migration
        )
        XCTAssertFalse(nextLaunch.showsMigrationNotice)
    }

    func testMigrationNoticeIsHiddenWithoutFormatInstructionWarnings() {
        let migratedOnly = PromptMigrationResult(migratedFeatures: [.summary], formatInstructionWarningFeatures: [])

        XCTAssertFalse(makeModel(migration: migratedOnly).showsMigrationNotice)
        XCTAssertFalse(makeModel(migration: nil).showsMigrationNotice)
    }

    func testMigrationNoticeIsHiddenWhenAlreadyShown() {
        defaults.set(true, forKey: SettingsStore.Key.promptMigrationNoticeShown.rawValue)
        let migration = PromptMigrationResult(
            migratedFeatures: [.diagram],
            formatInstructionWarningFeatures: [.diagram]
        )

        XCTAssertFalse(makeModel(migration: migration).showsMigrationNotice)
    }

    // MARK: - Login item

    func testEnablingRegistersTheLoginItem() throws {
        let service = FakeLoginItemService()
        let manager = LoginItemManager(service: service)
        XCTAssertFalse(manager.isEnabled)

        try manager.setEnabled(true)

        XCTAssertEqual(service.registerCalls, 1)
        XCTAssertTrue(manager.isEnabled)
    }

    func testDisablingUnregistersTheLoginItem() throws {
        let service = FakeLoginItemService()
        service.status = .enabled
        let manager = LoginItemManager(service: service)

        try manager.setEnabled(false)

        XCTAssertEqual(service.unregisterCalls, 1)
        XCTAssertFalse(manager.isEnabled)
    }

    func testRequiresApprovalIsReportedAsNotEnabled() {
        let service = FakeLoginItemService()
        service.status = .requiresApproval
        let manager = LoginItemManager(service: service)

        XCTAssertTrue(manager.requiresApproval)
        XCTAssertFalse(manager.isEnabled)
    }

    func testRegisterErrorIsPassedThroughAndLeavesTheStatusUnchanged() {
        let service = FakeLoginItemService()
        service.registerError = FakeLoginItemError()
        let manager = LoginItemManager(service: service)

        XCTAssertThrowsError(try manager.setEnabled(true)) { error in
            XCTAssertEqual(error as? FakeLoginItemError, FakeLoginItemError())
        }
        XCTAssertFalse(manager.isEnabled)
    }

    func testUnregisterErrorIsPassedThrough() {
        let service = FakeLoginItemService()
        service.status = .enabled
        service.unregisterError = FakeLoginItemError()
        let manager = LoginItemManager(service: service)

        XCTAssertThrowsError(try manager.setEnabled(false))
        XCTAssertTrue(manager.isEnabled)
    }

    func testMockControlTogglesAndReportsAFailedToggle() throws {
        let control = FakeLoginItemControl()

        try control.setEnabled(true)
        XCTAssertTrue(control.isEnabled)

        control.failNextToggle = true
        XCTAssertThrowsError(try control.setEnabled(false))
        XCTAssertTrue(control.isEnabled, "a failed toggle must not change the state")

        try control.setEnabled(false)
        XCTAssertFalse(control.isEnabled)
    }

    // MARK: - Hotkey formatting and capture

    func testFormatsControlOptionRAsTheDefaultShortcut() {
        XCTAssertEqual(
            HotkeyFormatter.text(
                keyCode: GlobalHotkeyManager.defaultKeyCode,
                carbonModifiers: GlobalHotkeyManager.defaultCarbonModifiers
            ),
            "⌃⌥R"
        )
    }

    func testFormatsShiftCommandSpaceInMenuOrder() {
        XCTAssertEqual(
            HotkeyFormatter.text(keyCode: 49, carbonModifiers: UInt32(cmdKey | shiftKey)),
            "⇧⌘Space"
        )
    }

    func testFormatsAllModifiersInMenuOrder() {
        let all = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        XCTAssertEqual(HotkeyFormatter.modifierSymbols(carbonModifiers: all), "⌃⌥⇧⌘")
    }

    func testUnknownKeyCodeIsShownAsHashNumber() {
        XCTAssertEqual(HotkeyFormatter.keyName(keyCode: 200), "#200")
        XCTAssertEqual(HotkeyFormatter.text(keyCode: 200, carbonModifiers: UInt32(cmdKey)), "⌘#200")
    }

    func testBareEscapeCancelsRecording() {
        XCTAssertEqual(
            HotkeyFormatter.evaluate(keyCode: HotkeyFormatter.escapeKeyCode, carbonModifiers: 0),
            .cancel
        )
    }

    func testKeyWithoutAModifierIsRefused() {
        XCTAssertEqual(HotkeyFormatter.evaluate(keyCode: 15, carbonModifiers: 0), .needsModifier)
    }

    func testEscapeWithAModifierIsRecordedAsAShortcut() {
        XCTAssertEqual(
            HotkeyFormatter.evaluate(keyCode: HotkeyFormatter.escapeKeyCode, carbonModifiers: UInt32(cmdKey)),
            .record(keyCode: 53, carbonModifiers: UInt32(cmdKey))
        )
    }

    func testControlOptionKeyIsRecorded() {
        XCTAssertEqual(
            HotkeyFormatter.evaluate(keyCode: 15, carbonModifiers: UInt32(controlKey | optionKey)),
            .record(keyCode: 15, carbonModifiers: UInt32(controlKey | optionKey))
        )
    }

    func testAppKitModifierFlagsMapToCarbonBits() {
        XCTAssertEqual(
            HotkeyFormatter.carbonModifiers(from: [.control, .option]),
            UInt32(controlKey | optionKey)
        )
        XCTAssertEqual(
            HotkeyFormatter.carbonModifiers(from: [.command, .shift]),
            UInt32(cmdKey | shiftKey)
        )
        XCTAssertEqual(HotkeyFormatter.carbonModifiers(from: [.capsLock]), 0)
    }
}
