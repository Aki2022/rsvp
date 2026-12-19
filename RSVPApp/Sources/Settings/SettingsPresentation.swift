import Foundation
import RSVPCore

/// Catalog keys for the Settings screen and the AI and prompt messages.
///
/// Every key is a literal here, so the catalog test can find each one. Callers pass the key to
/// `Text(LocalizedStringKey(_:))` so the view follows the in-app language, not the system language.
enum SettingsPresentation {
    /// The `.lproj` bundle for one language. `String(localized:locale:)` does not change the lookup
    /// language, so strings read outside SwiftUI (such as the window title) use this bundle instead.
    static func bundle(for language: ResolvedLanguage) -> Bundle {
        let app = Bundle(for: SettingsStore.self)
        return app.path(forResource: language.rawValue, ofType: "lproj").flatMap(Bundle.init(path:)) ?? app
    }

    /// The font size as shown beside the slider and read out by VoiceOver: whole points.
    static func fontSizeText(_ size: Double) -> String {
        "\(Int(size)) pt"
    }

    static func providerNameKey(_ kind: AIProviderKind) -> String {
        switch kind {
        case .appleFoundationModels: "settings.ai.provider.appleFoundationModels"
        case .claudeCode: "settings.ai.provider.claudeCode"
        case .codex: "settings.ai.provider.codex"
        }
    }

    /// Where the text goes. Apple Foundation Models sends text off the Mac only for the cloud model.
    static func destinationKeys(_ kind: AIProviderKind) -> [String] {
        switch kind {
        case .appleFoundationModels:
            ["settings.ai.destination.onDevice", "settings.ai.destination.cloud"]
        case .claudeCode:
            ["settings.ai.destination.claudeCode"]
        case .codex:
            ["settings.ai.destination.codex"]
        }
    }

    static func languageKey(_ language: AppLanguage) -> String {
        switch language {
        case .system: "settings.language.system"
        case .japanese: "settings.language.japanese"
        case .english: "settings.language.english"
        }
    }

    static func resolvedLanguageKey(_ language: ResolvedLanguage) -> String {
        switch language {
        case .japanese: "settings.language.japanese"
        case .english: "settings.language.english"
        }
    }

    static func themeKey(_ theme: ReaderTheme) -> String {
        switch theme {
        case .system: "settings.theme.system"
        case .light: "settings.theme.light"
        case .dark: "settings.theme.dark"
        }
    }

    static func featureKey(_ feature: PromptFeature) -> String {
        switch feature {
        case .summary: "settings.prompt.feature.summary"
        case .quiz: "settings.prompt.feature.quiz"
        case .diagram: "settings.prompt.feature.diagram"
        }
    }

    /// Explicit messages for a prompt that cannot be used. None of them mention a fallback to the default.
    static func promptErrorKey(_ error: PromptLoadError) -> String {
        switch error {
        case .missing: "settings.prompt.error.missing"
        case .empty: "settings.prompt.error.empty"
        case .unreadable: "settings.prompt.error.unreadable"
        }
    }

    /// Messages for the AI failure categories. Each one has a catalog entry in both languages.
    static func aiErrorKey(_ error: AIError) -> String {
        switch error {
        case .contentRestricted: "ai.error.contentRestricted"
        case .contextExceeded: "ai.error.contextExceeded"
        case .unsupportedLanguage: "ai.error.unsupportedLanguage"
        case .rateLimited: "ai.error.rateLimited"
        case .networkOrTimeout: "ai.error.networkOrTimeout"
        case .cliOrAuth, .other: "ai.error.generic"
        }
    }
}
