import AppKit
import Foundation
import RSVPCore

/// Thread-safe snapshot of settings read by background AI providers.
final class LockedProviderSettings: @unchecked Sendable {
    struct Snapshot: Equatable, Sendable {
        var language: ResolvedLanguage = .japanese
        var selectedProvider: AIProviderKind = .appleFoundationModels
        var cloudModelEnabled = true
        var cloudConsentGranted = false
        var claudeCLIPath = ""
        var codexCLIPath = ""
    }

    private let lock = NSLock()
    private var storage = Snapshot()

    func read() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func update(_ body: (inout Snapshot) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        body(&storage)
    }
}

/// Connects the Reader and Settings UI to the active AI provider (`AppleFoundationModels`,
/// `ClaudeCode`, and later `Codex`), enforces prompt loading rules, handles first-send cloud
/// consent, and formats the seven spec error categories without auto-switching providers.
@MainActor
final class ProviderRouter {
    typealias ConsentPresenter = @MainActor (ResolvedLanguage) -> Bool

    private let settingsStore: SettingsStore
    private let promptStore: PromptStore
    private let snapshotBox = LockedProviderSettings()
    private let providers: [AIProviderKind: any AIProvider]
    private let consentPresenter: ConsentPresenter

    init(
        settingsStore: SettingsStore,
        promptStore: PromptStore,
        providers: [AIProviderKind: any AIProvider]? = nil,
        consentPresenter: ConsentPresenter? = nil
    ) {
        self.settingsStore = settingsStore
        self.promptStore = promptStore
        let box = self.snapshotBox
        let resolvedConsent: ConsentPresenter = consentPresenter ?? { language in
            Self.presentCloudConsentAlert(language: language)
        }
        self.consentPresenter = resolvedConsent

        if let providers {
            self.providers = providers
        } else {
            let afm = AppleFoundationModelsProvider(
                cloudEnabled: { box.read().cloudModelEnabled },
                cloudConsentGranted: { box.read().cloudConsentGranted },
                requestCloudConsent: {
                    await MainActor.run {
                        let currentLanguage = settingsStore.resolvedLanguage()
                        if settingsStore.cloudConsentGranted {
                            box.update { $0.cloudConsentGranted = true }
                            return true
                        }
                        let granted = resolvedConsent(currentLanguage)
                        if granted {
                            settingsStore.cloudConsentGranted = true
                            box.update { $0.cloudConsentGranted = true }
                        }
                        return granted
                    }
                },
                uiLanguage: { box.read().language }
            )
            let claude = ClaudeCodeProvider(
                commandProvider: { box.read().claudeCLIPath }
            )
            self.providers = [
                .appleFoundationModels: afm,
                .claudeCode: claude,
                .codex: PlaceholderCodexProvider(languageProvider: { box.read().language }),
            ]
        }
        syncSnapshot()
    }

    func syncSnapshot() {
        let current = LockedProviderSettings.Snapshot(
            language: settingsStore.resolvedLanguage(),
            selectedProvider: settingsStore.selectedProvider,
            cloudModelEnabled: settingsStore.cloudModelEnabled,
            cloudConsentGranted: settingsStore.cloudConsentGranted,
            claudeCLIPath: settingsStore.claudeCLIPath,
            codexCLIPath: settingsStore.codexCLIPath
        )
        snapshotBox.update { $0 = current }
    }

    func makeReaderHooks() -> ReaderAIHooks {
        ReaderAIHooks(
            summary: { [weak self] sourceText in
                guard let self else { throw ReaderAIError.unavailable }
                return try await self.runOnMainAndGenerate(.summary, sourceText: sourceText, targetQuizCount: 0)
            },
            quiz: { [weak self] sourceText, targetCount in
                guard let self else { throw ReaderAIError.unavailable }
                let output = try await self.runOnMainAndGenerate(.quiz, sourceText: sourceText, targetQuizCount: targetCount)
                return try Quiz.decode(output)
            },
            diagram: { [weak self] sourceText in
                guard let self else { throw ReaderAIError.unavailable }
                return try await self.runOnMainAndGenerate(.diagram, sourceText: sourceText, targetQuizCount: 0)
            }
        )
    }

    func availabilityMap() async -> [AIProviderKind: ProviderAvailability] {
        syncSnapshot()
        var result: [AIProviderKind: ProviderAvailability] = [:]
        for kind in AIProviderKind.allCases {
            if let provider = providers[kind] {
                result[kind] = await provider.availability()
            } else {
                let bundle = SettingsPresentation.bundle(for: settingsStore.resolvedLanguage())
                result[kind] = .unavailable(reason: String(localized: "ai.codex.unavailablePlaceholder", bundle: bundle))
            }
        }
        return result
    }

    // MARK: - Execution

    private nonisolated func runOnMainAndGenerate(
        _ feature: PromptFeature,
        sourceText: String,
        targetQuizCount: Int
    ) async throws -> String {
        let prepared = try await MainActor.run { () throws -> (AIProviderKind, any AIProvider, AIRequest, ResolvedLanguage) in
            self.syncSnapshot()
            let language = self.settingsStore.resolvedLanguage()
            let bundle = SettingsPresentation.bundle(for: language)
            let userPrompt: String
            do {
                userPrompt = try self.promptStore.loadPrompt(feature: feature, language: language)
            } catch let error as PromptLoadError {
                let reason = String(localized: String.LocalizationValue(SettingsPresentation.promptErrorKey(error)), bundle: bundle)
                let hint = String(localized: "ai.prompt.missingAction", bundle: bundle)
                throw ReaderAIError(detail: "\(reason) \(hint)", diagnostic: nil)
            } catch {
                let reason = String(localized: "settings.prompt.error.unreadable", bundle: bundle)
                let hint = String(localized: "ai.prompt.missingAction", bundle: bundle)
                throw ReaderAIError(detail: "\(reason) \(hint)", diagnostic: nil)
            }

            let selectedKind = self.settingsStore.selectedProvider
            guard let provider = self.providers[selectedKind] else {
                throw ReaderAIError.unavailable(in: bundle)
            }
            let request = AIRequest(
                sourceText: sourceText,
                userPrompt: userPrompt,
                language: language,
                feature: feature,
                targetQuizCount: targetQuizCount
            )
            return (selectedKind, provider, request, language)
        }

        let (selectedKind, provider, request, language) = prepared
        do {
            return try await provider.generate(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let readerError as ReaderAIError {
            throw readerError
        } catch let aiError as AIError {
            let mapped = await formatAIError(aiError, failedKind: selectedKind, language: language)
            throw mapped
        } catch {
            let mapped = await formatAIError(.other(error.localizedDescription), failedKind: selectedKind, language: language)
            throw mapped
        }
    }

    private func formatAIError(
        _ error: AIError,
        failedKind: AIProviderKind,
        language: ResolvedLanguage
    ) async -> ReaderAIError {
        let bundle = SettingsPresentation.bundle(for: language)
        var detail: String
        var diagnostic: String?

        switch error {
        case .contentRestricted:
            detail = String(localized: "ai.error.contentRestricted", bundle: bundle)
        case .contextExceeded:
            detail = String(localized: "ai.error.contextExceeded", bundle: bundle)
        case .unsupportedLanguage:
            detail = String(localized: "ai.error.unsupportedLanguage", bundle: bundle)
        case let .rateLimited(resetAt):
            if let resetAt {
                detail = String(
                    format: String(localized: "ai.error.rateLimitedWithDate", bundle: bundle),
                    Self.formatDate(resetAt, language: language)
                )
            } else {
                detail = String(localized: "ai.error.rateLimited", bundle: bundle)
            }
        case .networkOrTimeout:
            detail = String(localized: "ai.error.networkOrTimeout", bundle: bundle)
        case let .cliOrAuth(cliDetail, safeDiagnostic):
            detail = cliDetail
            diagnostic = safeDiagnostic
        case let .other(message):
            detail = message.isEmpty ? String(localized: "ai.error.generic", bundle: bundle) : message
        }

        // Spec: mention other available providers without switching automatically.
        let alternatives = await availableAlternativeNames(excluding: failedKind, bundle: bundle)
        if !alternatives.isEmpty {
            let separator = language == .japanese ? "・" : ", "
            let joined = alternatives.joined(separator: separator)
            let hint = String(format: String(localized: "ai.error.alternativeAvailable", bundle: bundle), joined)
            detail += " · \(hint)"
        }

        return ReaderAIError(detail: detail, diagnostic: diagnostic)
    }

    private func availableAlternativeNames(excluding failedKind: AIProviderKind, bundle: Bundle) async -> [String] {
        var names: [String] = []
        for kind in AIProviderKind.allCases where kind != failedKind {
            guard let provider = providers[kind] else { continue }
            if case .available = await provider.availability() {
                let key = String.LocalizationValue(SettingsPresentation.providerNameKey(kind))
                names.append(String(localized: key, bundle: bundle))
            }
        }
        return names
    }

    private static func formatDate(_ date: Date, language: ResolvedLanguage) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language.rawValue)
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private static func presentCloudConsentAlert(language: ResolvedLanguage) -> Bool {
        let bundle = SettingsPresentation.bundle(for: language)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = String(localized: "ai.consent.title", bundle: bundle)
        alert.informativeText = String(localized: "ai.consent.message", bundle: bundle)
        alert.addButton(withTitle: String(localized: "ai.consent.allow", bundle: bundle))
        alert.addButton(withTitle: String(localized: "ai.consent.decline", bundle: bundle))
        return alert.runModal() == .alertFirstButtonReturn
    }
}

private struct PlaceholderCodexProvider: AIProvider {
    let kind: AIProviderKind = .codex
    let languageProvider: @Sendable () -> ResolvedLanguage

    func availability() async -> ProviderAvailability {
        let bundle = SettingsPresentation.bundle(for: languageProvider())
        return .unavailable(reason: String(localized: "ai.codex.unavailablePlaceholder", bundle: bundle))
    }

    func generate(_ request: AIRequest) async throws -> String {
        let bundle = SettingsPresentation.bundle(for: request.language)
        throw AIError.other(String(localized: "ai.codex.unavailablePlaceholder", bundle: bundle))
    }
}
