import Foundation
import Observation
import RSVPCore

/// What the prompt editor shows for the selected language and feature.
enum PromptEditorState: Equatable, Sendable {
    /// The stored prompt is loaded into the draft and can be edited.
    case loaded
    /// The stored prompt could not be used. The draft stays empty and the default is never substituted.
    case failed(PromptLoadError)
}

/// Drives the Prompts tab: loads one language and feature, saves edits, resets to the default,
/// and owns the one-time migration notice.
@MainActor
@Observable
final class PromptEditorModel {
    @ObservationIgnored private let store: PromptStore
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let migration: PromptMigrationResult?

    private(set) var language: ResolvedLanguage
    private(set) var feature: PromptFeature
    private(set) var state: PromptEditorState = .loaded
    var draft: String = ""
    /// Set when a save was refused (for example blank text). The stored prompt is unchanged.
    private(set) var saveFailed = false

    init(
        store: PromptStore,
        settings: SettingsStore,
        migration: PromptMigrationResult? = nil,
        language: ResolvedLanguage = .japanese,
        feature: PromptFeature = .summary
    ) {
        self.store = store
        self.settings = settings
        self.migration = migration
        self.language = language
        self.feature = feature
        reload()
    }

    /// Switches the language or feature and loads that prompt.
    func select(language: ResolvedLanguage, feature: PromptFeature) {
        self.language = language
        self.feature = feature
        reload()
    }

    /// Loads the stored prompt. On any error the draft is cleared, never filled with the default.
    func reload() {
        saveFailed = false
        do {
            draft = try store.loadPrompt(feature: feature, language: language)
            state = .loaded
        } catch let error as PromptLoadError {
            draft = ""
            state = .failed(error)
        } catch {
            draft = ""
            state = .failed(.unreadable)
        }
    }

    /// Save is offered only for a usable prompt with some text in it.
    var canSave: Bool {
        state == .loaded && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Saves the draft. Returns `false` when the store refuses it; the previous file is kept.
    @discardableResult
    func save() -> Bool {
        guard canSave else { return false }
        do {
            try store.savePrompt(draft, feature: feature, language: language)
            saveFailed = false
            reload()
            return true
        } catch {
            saveFailed = true
            return false
        }
    }

    /// Replaces the stored prompt with the built-in default, then loads it.
    func resetToDefault() {
        do {
            try store.resetToDefault(feature: feature, language: language)
            reload()
        } catch {
            saveFailed = true
        }
    }

    /// The migration notice appears once: until dismissed, when the migrated prompts contain output-format text.
    var showsMigrationNotice: Bool {
        guard !settings.promptMigrationNoticeShown else { return false }
        return !(migration?.formatInstructionWarningFeatures.isEmpty ?? true)
    }

    /// Features whose migrated prompt contains output-format instructions the app now owns.
    var migrationWarningFeatures: [PromptFeature] {
        migration?.formatInstructionWarningFeatures ?? []
    }

    func dismissMigrationNotice() {
        settings.promptMigrationNoticeShown = true
    }
}
