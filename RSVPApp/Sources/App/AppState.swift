import AppKit
import Foundation
import Observation
import os
import RSVPCore

/// Owns the hotkey, clipboard reader, settings, history, prompts and the (single) Reader window.
@MainActor
@Observable
final class AppState {
    typealias ReaderPresenterFactory = (ReaderViewModel, @escaping () -> Void) -> any ReaderPresenting

    let hotkeyManager: GlobalHotkeyManager
    let settingsStore: SettingsStore
    let historyCoordinator: HistoryCoordinator
    let promptStore: PromptStore
    let loginItemManager: any LoginItemControlling
    let providerRouter: ProviderRouter

    private(set) var clipboardNotice: ClipboardNotice?
    /// The open Reader session, if any.
    private(set) var readerViewModel: ReaderViewModel?
    private(set) var promptMigrationResult: PromptMigrationResult?

    /// AI actions applied to every Reader that opens from now on (set by the provider layer).
    @ObservationIgnored var aiHooks: ReaderAIHooks = .none
    @ObservationIgnored var providerAvailability: [AIProviderKind: ProviderAvailability] = [:]
    @ObservationIgnored var refreshProviderAvailability: (@MainActor () async -> [AIProviderKind: ProviderAvailability])?
    /// Forwarded to every Reader alongside `HistoryCoordinator`.
    @ObservationIgnored var onSessionCompleted: ((ReaderSessionResult) -> Void)?
    @ObservationIgnored var onQuizCompleted: ((QuizAttempt) -> Void)?

    var appearance: ReaderAppearance {
        get { settingsStore.readerAppearance }
        set {
            settingsStore.theme = newValue.theme
            settingsStore.fontSize = newValue.maximumFontSize
        }
    }

    var wordsPerMinute: Int {
        get { settingsStore.initialWPM }
        set { settingsStore.initialWPM = newValue }
    }

    var localizedBundle: Bundle {
        SettingsPresentation.bundle(for: settingsStore.resolvedLanguage())
    }

    @ObservationIgnored private let clipboardReader: ClipboardReader
    @ObservationIgnored private let chunker: any ReaderChunking
    @ObservationIgnored private let appLocation: AppInstallLocation
    @ObservationIgnored private let presenterFactory: ReaderPresenterFactory
    @ObservationIgnored private let noticePresenter: any ClipboardNoticePresenting
    @ObservationIgnored private var readerPresenter: (any ReaderPresenting)?
    @ObservationIgnored private var historyWindowController: HistoryWindowController?
    @ObservationIgnored private var settingsWindowController: SettingsWindowController?
    @ObservationIgnored private var onboardingWindowController: OnboardingWindowController?
    @ObservationIgnored private var promptEditorModel: PromptEditorModel?

    var shouldAutoOpenOnboarding: Bool {
        !settingsStore.onboardingCompleted || appLocation != .inApplications
    }

    init(
        hotkeyManager: GlobalHotkeyManager = GlobalHotkeyManager(),
        clipboardReader: ClipboardReader = ClipboardReader(),
        chunker: (any ReaderChunking)? = nil,
        appLocation: AppInstallLocation = AppLocationChecker.currentLocation(),
        settingsStore: SettingsStore? = nil,
        historyCoordinator: HistoryCoordinator? = nil,
        promptStore: PromptStore = PromptStore(baseDirectory: PromptStore.defaultBaseDirectory),
        loginItemManager: any LoginItemControlling = LoginItemManager(),
        providerRouter: ProviderRouter? = nil,
        presenterFactory: @escaping ReaderPresenterFactory = { viewModel, onClosed in
            ReaderWindowController(viewModel: viewModel, onClosed: onClosed)
        },
        noticePresenter: any ClipboardNoticePresenting = ClipboardNoticeWindowController()
    ) {
        let resolvedSettings = settingsStore ?? SettingsStore()
        let resolvedHistory = historyCoordinator ?? HistoryCoordinator()
        let resolvedRouter = providerRouter ?? ProviderRouter(settingsStore: resolvedSettings, promptStore: promptStore)
        self.hotkeyManager = hotkeyManager
        self.clipboardReader = clipboardReader
        self.chunker = chunker ?? Self.defaultChunker()
        self.appLocation = appLocation
        self.settingsStore = resolvedSettings
        self.historyCoordinator = resolvedHistory
        self.promptStore = promptStore
        self.loginItemManager = loginItemManager
        self.providerRouter = resolvedRouter
        self.presenterFactory = presenterFactory
        self.noticePresenter = noticePresenter
        self.aiHooks = resolvedRouter.makeReaderHooks()
        self.refreshProviderAvailability = { [weak resolvedRouter] in
            await resolvedRouter?.availabilityMap() ?? [:]
        }

        resolvedHistory.bundleProvider = { [weak self] in
            self?.localizedBundle ?? .main
        }
        if let noticeWindow = noticePresenter as? ClipboardNoticeWindowController {
            noticeWindow.localeProvider = { [weak self] in
                self?.settingsStore.locale ?? .current
            }
        }
        hotkeyManager.onHotKeyPressed = { [weak self] in self?.readClipboard() }
    }

    var isReaderOpen: Bool { readerPresenter != nil }

    /// Migrates legacy prompts once, creates missing defaults, registers the saved hotkey,
    /// and opens onboarding automatically on first launch or outside the Applications folder.
    func start() {
        preparePrompts()
        hotkeyManager.update(
            keyCode: settingsStore.hotkeyKeyCode,
            carbonModifiers: settingsStore.hotkeyModifiers
        )
        if shouldAutoOpenOnboarding, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            openOnboarding()
        }
    }

    func preparePrompts() {
        guard promptMigrationResult == nil else { return }
        do {
            promptMigrationResult = try promptStore.migrateLegacyPromptsIfNeeded()
            try promptStore.ensureInitialFiles()
        } catch {
            Logger(subsystem: "com.rsvpclipboard.app", category: "prompts")
                .error("Prompt setup failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// The menu item and the hotkey both end up here.
    func readClipboard() {
        // An open Reader keeps its session: only bring it forward. The clipboard is
        // not even read, so no access prompt appears for a request that changes nothing.
        if let readerPresenter {
            readerPresenter.bringToFront()
            return
        }

        let result = clipboardReader.read()
        guard case let .text(text) = result else {
            if let notice = ClipboardNotice(result) {
                clipboardNotice = notice
                noticePresenter.show(notice)
            }
            return
        }

        clipboardNotice = nil
        let isOnboardingActive = !settingsStore.onboardingCompleted
            || (onboardingWindowController?.window?.isVisible == true)
        let isSample = isOnboardingActive && OnboardingSample.matches(text)
        openReader(for: text, isOnboardingSample: isSample)
    }

    /// Opens a Reader for `text`. Returns the view model, or `nil` when nothing readable remains.
    @discardableResult
    func openReader(for text: String, isOnboardingSample: Bool = false) -> ReaderViewModel? {
        if let readerPresenter {
            readerPresenter.bringToFront()
            return readerViewModel
        }

        guard let viewModel = ReaderViewModel(
            sourceText: text,
            chunker: chunker,
            wordsPerMinute: settingsStore.initialWPM,
            isOnboardingSample: isOnboardingSample,
            appearance: settingsStore.readerAppearance
        ) else {
            clipboardNotice = .urlsOnly
            noticePresenter.show(.urlsOnly)
            return nil
        }

        viewModel.locale = settingsStore.locale
        viewModel.localizedBundle = localizedBundle
        viewModel.aiHooks = aiHooks
        viewModel.onSessionCompleted = { [weak self] result in
            self?.historyCoordinator.recordSessionCompletion(result)
            self?.onSessionCompleted?(result)
        }
        viewModel.onQuizCompleted = { [weak self] attempt in
            self?.historyCoordinator.recordQuizAttempt(attempt)
            self?.onQuizCompleted?(attempt)
        }

        historyCoordinator.beginSession(isOnboardingSample: isOnboardingSample)

        let presenter = presenterFactory(viewModel) { [weak self] in
            self?.readerDidClose(viewModel)
        }
        readerViewModel = viewModel
        readerPresenter = presenter
        presenter.show()
        return viewModel
    }

    func openHistory() {
        let controller = historyWindowController ?? HistoryWindowController(
            coordinator: historyCoordinator,
            settings: settingsStore
        )
        historyWindowController = controller
        controller.show()
    }

    func openSettings() {
        preparePrompts()
        let promptModel = promptEditorModel ?? PromptEditorModel(
            store: promptStore,
            settings: settingsStore,
            migration: promptMigrationResult,
            language: settingsStore.resolvedLanguage()
        )
        promptEditorModel = promptModel
        promptModel.reload()

        let controller = settingsWindowController ?? makeSettingsWindowController(promptModel: promptModel)
        settingsWindowController = controller
        controller.show()
    }

    func openOnboarding() {
        let controller = onboardingWindowController ?? makeOnboardingWindowController()
        onboardingWindowController = controller
        controller.show()
    }

    func setHotkeyRecordingActive(_ isRecording: Bool) {
        if isRecording {
            hotkeyManager.unregister()
        } else {
            hotkeyManager.update(
                keyCode: settingsStore.hotkeyKeyCode,
                carbonModifiers: settingsStore.hotkeyModifiers
            )
        }
    }

    private func makeSettingsWindowController(promptModel: PromptEditorModel) -> SettingsWindowController {
        let actions = SettingsActions(
            changeHotkey: { [weak self] keyCode, modifiers in
                self?.hotkeyManager.update(keyCode: keyCode, carbonModifiers: modifiers)
            },
            exportHistoryCSV: { [weak self] in
                self?.historyCoordinator.exportCSVWithSavePanel()
            },
            deleteAllHistory: { [weak self] in
                try? self?.historyCoordinator.deleteAll()
            },
            setHotkeyRecordingActive: { [weak self] isRecording in
                self?.setHotkeyRecordingActive(isRecording)
            }
        )
        let view = SettingsView(
            settings: settingsStore,
            loginItem: loginItemManager,
            hotkeyStatus: { [weak self] in self?.hotkeyManager.registrationStatus },
            promptModel: promptModel,
            availability: providerAvailability,
            refreshAvailability: refreshProviderAvailability,
            actions: actions
        )
        return SettingsWindowController(settings: settingsStore, rootView: view)
    }

    private func makeOnboardingWindowController() -> OnboardingWindowController {
        let dependencies = OnboardingDependencies(
            location: appLocation,
            hotkeyStatus: { [weak self] in self?.hotkeyManager.registrationStatus },
            onChangeHotkey: { [weak self] keyCode, modifiers in
                self?.hotkeyManager.update(keyCode: keyCode, carbonModifiers: modifiers)
            },
            onSetHotkeyRecordingActive: { [weak self] isRecording in
                self?.setHotkeyRecordingActive(isRecording)
            },
            onOpenSampleReader: { [weak self] in
                guard let self else { return }
                let sample = OnboardingSample.text(for: self.settingsStore.resolvedLanguage())
                self.openReader(for: sample, isOnboardingSample: true)
            },
            checkAFMAvailability: { [weak self] in
                await self?.providerRouter.availabilityMap()[.appleFoundationModels]
                    ?? .unavailable(reason: "")
            },
            loginItem: loginItemManager,
            openApplications: {
                AppLocationChecker.openApplicationsFolder()
            },
            onFinish: {}
        )
        return OnboardingWindowController(settings: settingsStore, dependencies: dependencies)
    }

    private func readerDidClose(_ viewModel: ReaderViewModel) {
        guard readerViewModel === viewModel else { return }
        historyCoordinator.endSession()
        readerViewModel = nil
        // Release the controller after the window finished closing.
        let presenter = readerPresenter
        readerPresenter = nil
        DispatchQueue.main.async { _ = presenter }
    }

    private static func defaultChunker() -> any ReaderChunking {
        do {
            return try BudouXChunker()
        } catch {
            Logger(subsystem: "com.rsvpclipboard.app", category: "chunking")
                .error("BudouX model unavailable, falling back to whitespace splitting: \(String(describing: error), privacy: .public)")
            return FallbackWhitespaceChunker()
        }
    }
}

private struct FallbackWhitespaceChunker: ReaderChunking {
    func chunks(for source: String) -> [String] {
        TextCleaner.removingURLs(from: source)
            .split(whereSeparator: \.isWhitespace)
            .flatMap { piece -> [String] in
                let chars = Array(piece)
                guard chars.count > BudouXChunker.maximumChunkLength else { return [String(piece)] }
                return stride(from: 0, to: chars.count, by: BudouXChunker.maximumChunkLength).map { start in
                    String(chars[start..<min(start + BudouXChunker.maximumChunkLength, chars.count)])
                }
            }
    }
}
