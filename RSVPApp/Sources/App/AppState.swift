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
    @ObservationIgnored private let noteLoader: any NoteLoading
    @ObservationIgnored private let noteLoadTiming: NoteLoadTiming
    @ObservationIgnored private let noteFilePicker: @MainActor () -> URL?
    /// The note load in flight, if any. Tests await it.
    @ObservationIgnored private(set) var noteLoadTask: Task<Void, Never>?
    @ObservationIgnored private var noteLoadGeneration = 0
    @ObservationIgnored private let chunker: any ReaderChunking
    @ObservationIgnored private let appLocation: AppInstallLocation
    @ObservationIgnored private let presenterFactory: ReaderPresenterFactory
    @ObservationIgnored private let noticePresenter: any ClipboardNoticePresenting
    @ObservationIgnored let updater: any AppUpdating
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
        noteLoader: any NoteLoading = NoteReferenceLoader(),
        noteLoadTiming: NoteLoadTiming = .standard,
        noteFilePicker: @escaping @MainActor () -> URL? = { NoteFilePicker.choose() },
        presenterFactory: @escaping ReaderPresenterFactory = { viewModel, onClosed in
            ReaderWindowController(viewModel: viewModel, onClosed: onClosed)
        },
        noticePresenter: any ClipboardNoticePresenting = ClipboardNoticeWindowController(),
        updater: any AppUpdating = InactiveUpdater()
    ) {
        let resolvedSettings = settingsStore ?? SettingsStore()
        let resolvedHistory = historyCoordinator ?? HistoryCoordinator()
        let resolvedRouter = providerRouter ?? ProviderRouter(settingsStore: resolvedSettings, promptStore: promptStore)
        self.hotkeyManager = hotkeyManager
        self.clipboardReader = clipboardReader
        self.noteLoader = noteLoader
        self.noteLoadTiming = noteLoadTiming
        self.noteFilePicker = noteFilePicker
        self.chunker = chunker ?? Self.defaultChunker()
        self.appLocation = appLocation
        self.settingsStore = resolvedSettings
        self.historyCoordinator = resolvedHistory
        self.promptStore = promptStore
        self.loginItemManager = loginItemManager
        self.providerRouter = resolvedRouter
        self.presenterFactory = presenterFactory
        self.noticePresenter = noticePresenter
        self.updater = updater
        self.aiHooks = resolvedRouter.makeReaderHooks()
        self.refreshProviderAvailability = { [weak resolvedRouter] in
            await resolvedRouter?.availabilityMap() ?? [:]
        }

        resolvedHistory.onDeleteAll = { [weak resolvedSettings] in
            resolvedSettings?.metrics.setEnabled(false)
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
    func readClipboard(onOpen: Bool = false) {
        // An open Reader keeps its session: only bring it forward. The clipboard is
        // not even read, so no access prompt appears for a request that changes nothing.
        if let readerPresenter {
            readerPresenter.bringToFront()
            return
        }

        if onOpen && clipboardReader.isProtected {
            clipboardNotice = .protected
            noticePresenter.show(.protected)
            return
        }
        let result = clipboardReader.read()
        if case let .fileReference(reference) = result {
            readNote(reference)
            return
        }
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

    /// The menu's "Check for Updates…".
    func checkForUpdates() {
        updater.checkForUpdates()
    }

    /// Runs a command from an `rsvp-clipboard://` link. Returns false for links the app does not know.
    @discardableResult
    func handleOpenURL(_ url: URL) -> Bool {
        guard let command = AppURLCommand(url: url) else { return false }
        switch command {
        case .readClipboard:
            readClipboard()
        }
        return true
    }

    /// The "Open File…" menu item: read the copied path or note link, otherwise pick a `.md` / `.txt` file.
    func openNoteFile() {
        if let readerPresenter {
            readerPresenter.bringToFront()
            return
        }
        // A copied path or note link is the file the user means; the chooser is only the fallback.
        if case .fileReference(let reference) = clipboardReader.read() {
            readNote(reference)
            return
        }
        guard let url = noteFilePicker() else { return }
        readNote(.file(url))
    }

    /// Loads a note off the main thread, shows "fetching" when it is slow, gives up after the
    /// timeout, then opens the Reader with the cleaned text or explains the failure.
    func readNote(_ reference: ClipboardFileReference) {
        noteLoadTask?.cancel()
        noteLoadGeneration += 1
        let generation = noteLoadGeneration
        let loader = noteLoader
        let timing = noteLoadTiming

        noteLoadTask = Task { [weak self] in
            let loadingNotice = Task { [weak self] in
                try? await Task.sleep(for: timing.loadingNoticeDelay)
                guard !Task.isCancelled, let self, self.noteLoadGeneration == generation else { return }
                self.clipboardNotice = .noteLoading
                self.noticePresenter.show(.noteLoading)
            }
            let result = await NoteLoadRace.load(reference, with: loader, timeout: timing.timeout)
            loadingNotice.cancel()
            guard let self, self.noteLoadGeneration == generation else { return }
            self.finishNoteLoad(result)
        }
    }

    private func finishNoteLoad(_ result: Result<String, NoteLoadFailure>) {
        if clipboardNotice == .noteLoading {
            noticePresenter.dismiss()
        }
        switch result {
        case let .success(text):
            clipboardNotice = nil
            openReader(for: text)
        case let .failure(failure):
            clipboardNotice = .noteFailed(failure)
            noticePresenter.show(.noteFailed(failure))
        }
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

        if settingsStore.speechEnabled {
            viewModel.speech = AppleReaderSpeech()
        }
        viewModel.locale = settingsStore.locale
        viewModel.localizedBundle = localizedBundle
        viewModel.aiHooks = aiHooks
        let metrics = settingsStore.metrics
        let consent = isOnboardingSample ? nil : metrics.consent
        viewModel.onSessionCompleted = { [weak self] result in
            if let consent, !result.isOnboardingSample {
                metrics.recordReading(speech: result.session.speechEnabled == true, consent: consent)
            }
            self?.historyCoordinator.recordSessionCompletion(result)
            self?.onSessionCompleted?(result)
        }
        viewModel.onQuizCompleted = { [weak self] attempt in
            if let consent {
                metrics.recordQuiz(correct: attempt.correctCount, questions: attempt.questionCount, consent: consent)
            }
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
            actions: actions,
            updater: updater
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
