import Foundation
import Observation
import RSVPCore

/// User settings backed by `UserDefaults`.
///
/// Every value is validated on write and again on load, so an out-of-range or unknown
/// stored value falls back to a valid one instead of reaching the Reader.
@MainActor
@Observable
final class SettingsStore {
    /// UserDefaults keys. Prefixed `rsvp.` so they never collide with localization keys.
    enum Key: String, CaseIterable {
        case speechEnabled = "rsvp.settings.speechEnabled"
        case initialWPM = "rsvp.settings.initialWPM"
        case fontSize = "rsvp.settings.fontSize"
        case theme = "rsvp.settings.theme"
        case hotkeyKeyCode = "rsvp.settings.hotkeyKeyCode"
        case hotkeyModifiers = "rsvp.settings.hotkeyModifiers"
        case appLanguage = "rsvp.settings.appLanguage"
        case selectedProvider = "rsvp.settings.selectedProvider"
        case cloudModelEnabled = "rsvp.settings.cloudModelEnabled"
        case cloudConsentGranted = "rsvp.settings.cloudConsentGranted"
        case claudeCLIPath = "rsvp.settings.claudeCLIPath"
        case codexCLIPath = "rsvp.settings.codexCLIPath"
        case readOnOpen = "rsvp.settings.readOnOpen"
        case onboardingCompleted = "rsvp.settings.onboardingCompleted"
        case promptMigrationNoticeShown = "rsvp.settings.promptMigrationNoticeShown"
    }

    static let defaultInitialWPM = ReadingTiming.defaultWordsPerMinute
    static let defaultFontSize: CGFloat = ReaderAppearance.defaultMaximumFontSize
    static let defaultTheme: ReaderTheme = .system
    static let defaultHotkeyKeyCode = GlobalHotkeyManager.defaultKeyCode
    static let defaultHotkeyModifiers = GlobalHotkeyManager.defaultCarbonModifiers
    static let defaultAppLanguage: AppLanguage = .system
    static let defaultProvider: AIProviderKind = .appleFoundationModels

    let metrics: LocalMetrics
    @ObservationIgnored private let defaults: UserDefaults

    /// Observed backing values. The public properties clamp before storing, instead of
    /// reassigning inside a `didSet`, which would recurse under `@Observable`.
    private var storedInitialWPM: Int
    private var storedFontSize: CGFloat

    var speechEnabled: Bool {
        didSet { defaults.set(speechEnabled, forKey: Key.speechEnabled.rawValue) }
    }

    /// Reading speed in words per minute, clamped to `30...1200`.
    var initialWPM: Int {
        get { storedInitialWPM }
        set {
            storedInitialWPM = ReadingTiming.clamped(newValue)
            defaults.set(storedInitialWPM, forKey: Key.initialWPM.rawValue)
        }
    }

    /// Maximum font size in points, clamped to `24...128`.
    var fontSize: CGFloat {
        get { storedFontSize }
        set {
            storedFontSize = Self.clampedFontSize(newValue)
            defaults.set(Double(storedFontSize), forKey: Key.fontSize.rawValue)
        }
    }

    var theme: ReaderTheme {
        didSet { defaults.set(theme.rawValue, forKey: Key.theme.rawValue) }
    }

    var hotkeyKeyCode: UInt32 {
        didSet { defaults.set(Int(hotkeyKeyCode), forKey: Key.hotkeyKeyCode.rawValue) }
    }

    var hotkeyModifiers: UInt32 {
        didSet { defaults.set(Int(hotkeyModifiers), forKey: Key.hotkeyModifiers.rawValue) }
    }

    var appLanguage: AppLanguage {
        didSet { defaults.set(appLanguage.rawValue, forKey: Key.appLanguage.rawValue) }
    }

    var selectedProvider: AIProviderKind {
        didSet { defaults.set(selectedProvider.rawValue, forKey: Key.selectedProvider.rawValue) }
    }

    var cloudModelEnabled: Bool {
        didSet { defaults.set(cloudModelEnabled, forKey: Key.cloudModelEnabled.rawValue) }
    }

    var cloudConsentGranted: Bool {
        didSet { defaults.set(cloudConsentGranted, forKey: Key.cloudConsentGranted.rawValue) }
    }

    var claudeCLIPath: String {
        didSet { defaults.set(claudeCLIPath, forKey: Key.claudeCLIPath.rawValue) }
    }

    var codexCLIPath: String {
        didSet { defaults.set(codexCLIPath, forKey: Key.codexCLIPath.rawValue) }
    }

    var readOnOpen: Bool {
        didSet { defaults.set(readOnOpen, forKey: Key.readOnOpen.rawValue) }
    }

    var onboardingCompleted: Bool {
        didSet { defaults.set(onboardingCompleted, forKey: Key.onboardingCompleted.rawValue) }
    }

    var promptMigrationNoticeShown: Bool {
        didSet { defaults.set(promptMigrationNoticeShown, forKey: Key.promptMigrationNoticeShown.rawValue) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        metrics = LocalMetrics(defaults: defaults)
        speechEnabled = defaults.bool(forKey: Key.speechEnabled.rawValue)
        storedInitialWPM = ReadingTiming.clamped(
            defaults.object(forKey: Key.initialWPM.rawValue) as? Int ?? Self.defaultInitialWPM
        )
        storedFontSize = Self.clampedFontSize(
            (defaults.object(forKey: Key.fontSize.rawValue) as? Double).map { CGFloat($0) } ?? Self.defaultFontSize
        )
        theme = defaults.string(forKey: Key.theme.rawValue).flatMap(ReaderTheme.init(rawValue:)) ?? Self.defaultTheme
        hotkeyKeyCode = (defaults.object(forKey: Key.hotkeyKeyCode.rawValue) as? Int)
            .flatMap { UInt32(exactly: $0) } ?? Self.defaultHotkeyKeyCode
        hotkeyModifiers = (defaults.object(forKey: Key.hotkeyModifiers.rawValue) as? Int)
            .flatMap { UInt32(exactly: $0) } ?? Self.defaultHotkeyModifiers
        appLanguage = defaults.string(forKey: Key.appLanguage.rawValue)
            .flatMap(AppLanguage.init(rawValue:)) ?? Self.defaultAppLanguage
        selectedProvider = defaults.string(forKey: Key.selectedProvider.rawValue)
            .flatMap(AIProviderKind.init(rawValue:)) ?? Self.defaultProvider
        cloudModelEnabled = defaults.object(forKey: Key.cloudModelEnabled.rawValue) as? Bool ?? true
        cloudConsentGranted = defaults.object(forKey: Key.cloudConsentGranted.rawValue) as? Bool ?? false
        claudeCLIPath = defaults.string(forKey: Key.claudeCLIPath.rawValue) ?? ""
        codexCLIPath = defaults.string(forKey: Key.codexCLIPath.rawValue) ?? ""
        readOnOpen = defaults.object(forKey: Key.readOnOpen.rawValue) as? Bool ?? true
        onboardingCompleted = defaults.object(forKey: Key.onboardingCompleted.rawValue) as? Bool ?? false
        promptMigrationNoticeShown = defaults.object(forKey: Key.promptMigrationNoticeShown.rawValue) as? Bool ?? false
    }

    /// Clamps a font size to the Reader's supported range, `24...128` points.
    static func clampedFontSize(_ size: CGFloat) -> CGFloat {
        min(max(size, ReaderAppearance.minimumFontSize), ReaderAppearance.defaultMaximumFontSize)
    }

    /// The language the UI and the AI output use. `.system` follows the preferred languages.
    func resolvedLanguage(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        appLanguage.resolvedLanguage(preferredLanguages: preferredLanguages)
    }

    /// Locale applied to the SwiftUI environment, so the UI follows the in-app language setting.
    var locale: Locale {
        Locale(identifier: resolvedLanguage().rawValue)
    }

    var readerAppearance: ReaderAppearance {
        ReaderAppearance(theme: theme, maximumFontSize: fontSize)
    }
}
