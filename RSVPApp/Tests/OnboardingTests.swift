import AppKit
import Carbon
import Foundation
import RSVPCore
import XCTest
@testable import RSVPClipboard

// MARK: - Doubles

private struct OnboardingFakeLoginError: Error {}

/// Stands in for `LoginItemControlling`, so no real login item is ever registered.
@MainActor
private final class OnboardingFakeLoginItem: LoginItemControlling {
    var isEnabled = false
    var requiresApproval = false
    var toggleError: Error?
    private(set) var setCalls: [Bool] = []

    func setEnabled(_ enabled: Bool) throws {
        setCalls.append(enabled)
        if let toggleError { throw toggleError }
        isEnabled = enabled
    }
}

/// Records what the model hands to the app, so each callback can be checked.
@MainActor
private final class OnboardingCallRecorder {
    var hotkeyChanges: [(UInt32, UInt32)] = []
    var recordingEvents: [Bool] = []
    var sampleOpens = 0
    var openApplicationsCalls = 0
    var finishes = 0
    var afmChecks = 0
}

/// A check whose result the test releases by hand, to prove a stale result is ignored.
@MainActor
private final class GatedAvailabilityCheck {
    private(set) var pending: [CheckedContinuation<ProviderAvailability, Never>] = []

    func check() async -> ProviderAvailability {
        await withCheckedContinuation { continuation in
            pending.append(continuation)
        }
    }

    /// Releases the oldest waiting check with `result`.
    func releaseOldest(_ result: ProviderAvailability) {
        guard !pending.isEmpty else { return }
        pending.removeFirst().resume(returning: result)
    }

    /// Releases the newest waiting check with `result`.
    func releaseNewest(_ result: ProviderAvailability) {
        guard !pending.isEmpty else { return }
        pending.removeLast().resume(returning: result)
    }
}

@MainActor
private final class OnboardingFixture {
    let suiteName = "rsvp.onboarding-tests.\(UUID().uuidString)"
    let settings: SettingsStore
    let loginItem = OnboardingFakeLoginItem()
    let recorder = OnboardingCallRecorder()
    let model: OnboardingModel

    init(
        location: AppInstallLocation = .inApplications,
        availability: ProviderAvailability = .available,
        check: GatedAvailabilityCheck? = nil,
        hotkeyStatus: HotkeyRegistrationStatus? = nil,
        language: AppLanguage = .english,
        requiresApproval: Bool = false
    ) {
        let defaults = UserDefaults(suiteName: suiteName)!
        settings = SettingsStore(defaults: defaults)
        settings.appLanguage = language
        loginItem.requiresApproval = requiresApproval
        let recorder = self.recorder
        let loginItem = self.loginItem
        model = OnboardingModel(
            settings: settings,
            location: location,
            hotkeyStatus: { hotkeyStatus },
            onChangeHotkey: { keyCode, modifiers in recorder.hotkeyChanges.append((keyCode, modifiers)) },
            onSetHotkeyRecordingActive: { recorder.recordingEvents.append($0) },
            onOpenSampleReader: { recorder.sampleOpens += 1 },
            checkAFMAvailability: {
                recorder.afmChecks += 1
                if let check { return await check.check() }
                return availability
            },
            loginItem: loginItem,
            openApplications: { recorder.openApplicationsCalls += 1 },
            onFinish: { recorder.finishes += 1 }
        )
    }

    func tearDown() {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }
}

// MARK: - AppLocationChecker

final class AppLocationCheckerTests: XCTestCase {
    private let home = "/srv/home/tester"

    private func classify(_ path: String) -> AppInstallLocation {
        AppLocationChecker.classify(bundlePath: path, homeDirectory: home)
    }

    func testApplicationsFolderIsInApplications() {
        XCTAssertEqual(classify("/Applications/RSVP Clipboard.app"), .inApplications)
    }

    func testNestedFolderInsideApplicationsIsInApplications() {
        XCTAssertEqual(classify("/Applications/Tools/RSVP Clipboard.app"), .inApplications)
    }

    func testUserApplicationsFolderIsInApplications() {
        XCTAssertEqual(classify("/srv/home/tester/Applications/RSVP Clipboard.app"), .inApplications)
    }

    func testUserApplicationsFolderWithTrailingSlashHomeIsInApplications() {
        let result = AppLocationChecker.classify(
            bundlePath: "/srv/home/tester/Applications/RSVP Clipboard.app",
            homeDirectory: "/srv/home/tester/"
        )
        XCTAssertEqual(result, .inApplications)
    }

    func testGatekeeperTranslocationPathIsAppTranslocated() {
        XCTAssertEqual(
            classify("/private/var/folders/zz/T/AppTranslocation/3F2A-91/d/RSVP Clipboard.app"),
            .appTranslocated
        )
    }

    func testTranslocationPathWithoutPrivatePrefixIsAppTranslocated() {
        XCTAssertEqual(
            classify("/var/folders/zz/T/AppTranslocation/3F2A-91/d/RSVP Clipboard.app"),
            .appTranslocated
        )
    }

    func testDownloadsDesktopAndDerivedDataAreOutsideApplications() {
        let paths = [
            "/srv/home/tester/Downloads/RSVP Clipboard.app",
            "/srv/home/tester/Desktop/RSVP Clipboard.app",
            "/srv/home/tester/Library/Developer/Xcode/DerivedData/RSVP/Build/Products/Debug/RSVP Clipboard.app",
            "/tmp/RSVP Clipboard.app",
        ]
        for path in paths {
            XCTAssertEqual(classify(path), .outsideApplications, path)
        }
    }

    func testLookAlikeFoldersAreNotTheApplicationsFolder() {
        XCTAssertEqual(classify("/ApplicationsOld/RSVP Clipboard.app"), .outsideApplications)
        XCTAssertEqual(classify("/srv/home/tester/ApplicationsOld/RSVP Clipboard.app"), .outsideApplications)
    }

    func testParentReferencesAreResolvedBeforeClassifying() {
        XCTAssertEqual(
            classify("/Applications/../srv/home/tester/Downloads/RSVP Clipboard.app"),
            .outsideApplications
        )
    }

    func testCurrentLocationClassifiesTheBundleURL() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("onboarding-location-\(UUID().uuidString)", isDirectory: true)
        let app = directory.appendingPathComponent("RSVP Clipboard.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let bundle = try XCTUnwrap(Bundle(url: app))
        XCTAssertEqual(
            AppLocationChecker.currentLocation(bundle: bundle, homeDirectory: home),
            .outsideApplications
        )
    }
}

// MARK: - OnboardingModel: location, steps and completion

@MainActor
final class OnboardingModelTests: XCTestCase {
    private var fixtures: [OnboardingFixture] = []

    override func tearDown() {
        fixtures.forEach { $0.tearDown() }
        fixtures = []
        super.tearDown()
    }

    private func makeFixture(
        location: AppInstallLocation = .inApplications,
        availability: ProviderAvailability = .available,
        check: GatedAvailabilityCheck? = nil,
        hotkeyStatus: HotkeyRegistrationStatus? = nil,
        language: AppLanguage = .english,
        requiresApproval: Bool = false
    ) -> OnboardingFixture {
        let fixture = OnboardingFixture(
            location: location,
            availability: availability,
            check: check,
            hotkeyStatus: hotkeyStatus,
            language: language,
            requiresApproval: requiresApproval
        )
        fixtures.append(fixture)
        return fixture
    }

    // MARK: Location banner

    func testBannerIsShownWhenTranslocatedOrOutsideApplications() {
        XCTAssertTrue(makeFixture(location: .appTranslocated).model.showsLocationWarning)
        XCTAssertTrue(makeFixture(location: .outsideApplications).model.showsLocationWarning)
    }

    func testBannerIsClearedInsideApplications() {
        XCTAssertFalse(makeFixture(location: .inApplications).model.showsLocationWarning)
    }

    func testContinueAnywayHidesTheBannerWithoutChangingTheStep() {
        let fixture = makeFixture(location: .outsideApplications)
        fixture.model.continueWithoutMoving()

        XCTAssertFalse(fixture.model.showsLocationWarning)
        XCTAssertEqual(fixture.model.step, .overview)
    }

    func testOpenApplicationsIsForwardedToTheApp() {
        let fixture = makeFixture(location: .appTranslocated)
        fixture.model.openApplications()

        XCTAssertEqual(fixture.recorder.openApplicationsCalls, 1)
        XCTAssertTrue(fixture.model.showsLocationWarning, "opening the folder does not dismiss the warning")
    }

    // MARK: Steps

    func testStepsRunInTheSpecifiedOrderAcrossFiveSteps() {
        let model = makeFixture().model
        XCTAssertEqual(OnboardingStep.allCases, [.overview, .shortcut, .sample, .aiCheck, .launch])

        XCTAssertEqual(model.step, .overview)
        model.advance()
        XCTAssertEqual(model.step, .shortcut)
        model.advance()
        XCTAssertEqual(model.step, .sample)
        model.advance()
        XCTAssertEqual(model.step, .aiCheck)
        model.advance()
        XCTAssertEqual(model.step, .launch)
        XCTAssertTrue(model.isLastStep)
    }

    func testAdvancingPastTheLastStepStaysOnTheLastStep() {
        let model = makeFixture().model
        for _ in 0..<10 { model.advance() }
        XCTAssertEqual(model.step, .launch)
    }

    func testGoingBackReturnsStepByStepAndStopsAtTheFirst() {
        let model = makeFixture().model
        XCTAssertFalse(model.canGoBack)

        for _ in 0..<4 { model.advance() }
        model.goBack()
        XCTAssertEqual(model.step, .aiCheck)
        model.goBack()
        model.goBack()
        model.goBack()
        XCTAssertEqual(model.step, .overview)
        model.goBack()
        XCTAssertEqual(model.step, .overview)
        XCTAssertFalse(model.canGoBack)
    }

    func testOnboardingDoesNotCompleteWhileStepping() {
        let fixture = makeFixture()
        for _ in 0..<5 { fixture.model.advance() }
        fixture.model.goBack()

        XCTAssertFalse(fixture.settings.onboardingCompleted)
        XCTAssertEqual(fixture.recorder.finishes, 0)
    }

    // MARK: Shortcut

    func testShortcutTextFollowsTheStoredShortcut() {
        let fixture = makeFixture()
        XCTAssertEqual(fixture.model.shortcutText, "⌃⌥R")
    }

    func testChangingTheShortcutStoresItAndHandsItToTheApp() {
        let fixture = makeFixture()
        fixture.model.changeHotkey(17, UInt32(cmdKey | shiftKey))

        XCTAssertEqual(fixture.settings.hotkeyKeyCode, 17)
        XCTAssertEqual(fixture.settings.hotkeyModifiers, UInt32(cmdKey | shiftKey))
        XCTAssertEqual(fixture.recorder.hotkeyChanges.count, 1)
        XCTAssertEqual(fixture.recorder.hotkeyChanges.first?.0, 17)
        XCTAssertEqual(fixture.recorder.hotkeyChanges.first?.1, UInt32(cmdKey | shiftKey))
        XCTAssertEqual(fixture.model.shortcutText, "⇧⌘T")
    }

    func testRecordingStateIsForwardedToTheApp() {
        let fixture = makeFixture()
        fixture.model.setHotkeyRecordingActive(true)
        fixture.model.setHotkeyRecordingActive(false)

        XCTAssertEqual(fixture.recorder.recordingEvents, [true, false])
    }

    func testRegistrationFailureFromTheAppIsReported() {
        let fixture = makeFixture(hotkeyStatus: .failed(-9878))
        XCTAssertEqual(fixture.model.hotkeyRegistrationStatus, .failed(-9878))
    }

    // MARK: Sample instruction when the shortcut failed to register

    func testSampleInstructionTellsToPressTheShortcutOnlyWhenItIsNotKnownToHaveFailed() {
        XCTAssertEqual(makeFixture(hotkeyStatus: nil).model.sampleInstruction, .pressShortcut)
        XCTAssertEqual(makeFixture(hotkeyStatus: .registered).model.sampleInstruction, .pressShortcut)
        XCTAssertEqual(makeFixture(hotkeyStatus: .failed(-9878)).model.sampleInstruction, .useButtonOrMenu)
    }

    func testSampleInstructionFollowsTheLiveRegistrationStatus() {
        var status: HotkeyRegistrationStatus? = .registered
        let model = OnboardingModel(
            settings: SettingsStore(defaults: UserDefaults(suiteName: "rsvp.onboarding-tests.\(UUID().uuidString)")!),
            location: .inApplications,
            hotkeyStatus: { status },
            checkAFMAvailability: { .available },
            loginItem: OnboardingFakeLoginItem()
        )
        XCTAssertEqual(model.sampleInstruction, .pressShortcut)
        status = .failed(-9878)
        XCTAssertEqual(model.sampleInstruction, .useButtonOrMenu, "a later failed registration is reflected at once")
        status = .registered
        XCTAssertEqual(model.sampleInstruction, .pressShortcut)
    }

    /// The failure text must name the real button and menu item, in each language, or it points at nothing.
    func testFailedShortcutInstructionNamesTheButtonAndTheMenuItemInBothLanguages() {
        for language in ResolvedLanguage.allCases {
            let bundle = SettingsPresentation.bundle(for: language)
            func value(_ key: String) -> String {
                bundle.localizedString(forKey: key, value: "MISSING", table: nil)
            }
            let instruction = value("onboarding.sample.step.noHotkey")
            XCTAssertNotEqual(instruction, "MISSING", "\(language)")
            XCTAssertTrue(instruction.contains(value("onboarding.sample.openReader")), "\(language): names the button")
            XCTAssertTrue(instruction.contains(value("menu.readClipboard")), "\(language): names the menu item")
        }
    }

    // MARK: Sample

    func testOpeningTheSampleIsForwardedAndDoesNotFinishOnboarding() {
        let fixture = makeFixture()
        fixture.model.openSampleReader()

        XCTAssertEqual(fixture.recorder.sampleOpens, 1)
        XCTAssertEqual(fixture.recorder.finishes, 0)
        XCTAssertFalse(fixture.settings.onboardingCompleted)
    }

    func testSampleTextIsJapaneseForJapaneseAndEnglishOtherwise() {
        let japanese = makeFixture(language: .japanese).model.sampleText
        let english = makeFixture(language: .english).model.sampleText

        XCTAssertTrue(containsJapanese(japanese))
        XCTAssertFalse(containsJapanese(english))
        XCTAssertFalse(english.isEmpty)
        XCTAssertEqual(OnboardingSample.text(for: .japanese), japanese)
        XCTAssertEqual(OnboardingSample.text(for: .english), english)
    }

    private func containsJapanese(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }
    }

    // MARK: AI check

    func testAvailableProviderIsShownAsAvailable() async {
        let fixture = makeFixture(availability: .available)
        await fixture.model.performAFMCheck()

        XCTAssertEqual(fixture.model.afmState, .finished(.available))
        XCTAssertEqual(fixture.recorder.afmChecks, 1)
    }

    func testUnavailableProviderKeepsItsReason() async {
        let reason = "Apple Intelligence is off"
        let fixture = makeFixture(availability: .unavailable(reason: reason))
        await fixture.model.performAFMCheck()

        XCTAssertEqual(fixture.model.afmState, .finished(.unavailable(reason: reason)))
    }

    func testRetryRunsTheCheckAgain() async {
        let fixture = makeFixture(availability: .unavailable(reason: "not ready"))
        await fixture.model.performAFMCheck()
        await fixture.model.performAFMCheck()

        XCTAssertEqual(fixture.recorder.afmChecks, 2)
    }

    func testCheckingStateIsShownWhileTheCheckRuns() async {
        let gate = GatedAvailabilityCheck()
        let fixture = makeFixture(check: gate)

        let task = Task { await fixture.model.performAFMCheck() }
        let started = await waitUntil { fixture.model.afmState == .checking }
        XCTAssertTrue(started)

        gate.releaseOldest(.available)
        await task.value
        XCTAssertEqual(fixture.model.afmState, .finished(.available))
    }

    /// The newer check finishes first; the older one returns later and must not overwrite it.
    func testAStaleCheckResultDoesNotOverwriteTheNewerOne() async {
        let gate = GatedAvailabilityCheck()
        let fixture = makeFixture(check: gate)

        let first = Task { await fixture.model.performAFMCheck() }
        let firstWaiting = await waitUntil { fixture.recorder.afmChecks == 1 }
        XCTAssertTrue(firstWaiting)

        let second = Task { await fixture.model.performAFMCheck() }
        let secondWaiting = await waitUntil { fixture.recorder.afmChecks == 2 }
        XCTAssertTrue(secondWaiting)

        gate.releaseNewest(.available)
        await second.value
        XCTAssertEqual(fixture.model.afmState, .finished(.available))

        gate.releaseOldest(.unavailable(reason: "stale"))
        await first.value

        XCTAssertEqual(fixture.model.afmState, .finished(.available))
    }

    // MARK: Launch at login

    func testLaunchToggleUpdatesTheLoginItem() {
        let fixture = makeFixture()
        XCTAssertFalse(fixture.model.launchAtLoginEnabled)

        fixture.model.setLaunchAtLogin(true)
        XCTAssertTrue(fixture.loginItem.isEnabled)
        XCTAssertTrue(fixture.model.launchAtLoginEnabled)
        XCTAssertFalse(fixture.model.launchAtLoginFailed)

        fixture.model.setLaunchAtLogin(false)
        XCTAssertFalse(fixture.loginItem.isEnabled)
        XCTAssertFalse(fixture.model.launchAtLoginEnabled)
        XCTAssertEqual(fixture.loginItem.setCalls, [true, false])
    }

    func testLoginItemFailureIsSurfacedAndStateStaysAccurate() {
        let fixture = makeFixture()
        fixture.loginItem.toggleError = OnboardingFakeLoginError()

        fixture.model.setLaunchAtLogin(true)

        XCTAssertTrue(fixture.model.launchAtLoginFailed)
        XCTAssertFalse(fixture.model.launchAtLoginEnabled)
        XCTAssertFalse(fixture.loginItem.isEnabled)
    }

    func testLoginItemFailureClearsAfterASuccessfulToggle() {
        let fixture = makeFixture()
        fixture.loginItem.toggleError = OnboardingFakeLoginError()
        fixture.model.setLaunchAtLogin(true)
        fixture.loginItem.toggleError = nil

        fixture.model.setLaunchAtLogin(true)

        XCTAssertFalse(fixture.model.launchAtLoginFailed)
        XCTAssertTrue(fixture.model.launchAtLoginEnabled)
    }

    func testRequiresApprovalFromTheSystemIsShown() {
        let fixture = makeFixture(requiresApproval: true)
        XCTAssertTrue(fixture.model.launchAtLoginRequiresApproval)
        XCTAssertFalse(fixture.model.launchAtLoginEnabled)
    }

    // MARK: Completion

    func testFinishMarksOnboardingCompleteAndCallsOnFinish() {
        let fixture = makeFixture()
        fixture.model.finish()

        XCTAssertTrue(fixture.settings.onboardingCompleted)
        XCTAssertEqual(fixture.recorder.finishes, 1)
    }

    func testCompletionSurvivesANewStoreOnTheSameDefaults() {
        let fixture = makeFixture()
        fixture.model.finish()

        XCTAssertTrue(SettingsStore(defaults: UserDefaults(suiteName: fixture.suiteName)!).onboardingCompleted)
    }
}

// MARK: - Sample reading never reaches Reading History

@MainActor
private final class OnboardingFakePresenter: ReaderPresenting {
    var onClosed: (() -> Void)?
    func show() {}
    func bringToFront() {}
    func close() { onClosed?() }
}

@MainActor
private final class OnboardingNoticeSink: ClipboardNoticePresenting {
    func show(_ notice: ClipboardNotice) {}
}

private final class OnboardingFakePasteboard: PasteboardProviding, @unchecked Sendable {
    var accessBehavior: NSPasteboard.AccessBehavior = .default
    var types: [NSPasteboard.PasteboardType]? = [.string]
    var text: String?

    init(text: String?) {
        self.text = text
    }

    func string(forType dataType: NSPasteboard.PasteboardType) -> String? {
        dataType == .string ? text : nil
    }
}

@MainActor
final class OnboardingSampleReadingTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("OnboardingSampleReadingTests-\(UUID().uuidString)", isDirectory: true)
    private var suiteName = ""
    private var presenters: [OnboardingFakePresenter] = []

    override func tearDown() {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: directory)
        presenters = []
        super.tearDown()
    }

    /// Builds an `AppState` the way the app does, with a temporary history file and a fake Reader window.
    private func makeAppState(
        pasteboardText: String? = nil,
        onboardingCompleted: Bool = false,
        appLocation: AppInstallLocation = .inApplications
    ) -> (AppState, HistoryCoordinator, SettingsStore) {
        suiteName = "rsvp.onboarding-reader-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let settings = SettingsStore(defaults: defaults)
        settings.onboardingCompleted = onboardingCompleted
        let historyStore = ReadingHistoryStore(fileURL: directory.appendingPathComponent("history.json"))
        let history = HistoryCoordinator(store: historyStore)
        let state = AppState(
            clipboardReader: ClipboardReader(pasteboard: OnboardingFakePasteboard(text: pasteboardText)),
            chunker: WhitespaceChunker(),
            appLocation: appLocation,
            settingsStore: settings,
            historyCoordinator: history,
            promptStore: PromptStore(baseDirectory: directory),
            loginItemManager: OnboardingFakeLoginItem(),
            presenterFactory: { [unowned self] _, onClosed in
                let presenter = OnboardingFakePresenter()
                presenter.onClosed = onClosed
                self.presenters.append(presenter)
                return presenter
            },
            noticePresenter: OnboardingNoticeSink()
        )
        return (state, history, settings)
    }

    func testFinishingTheOnboardingSampleSavesNoSession() throws {
        let (state, history, _) = makeAppState()

        let viewModel = try XCTUnwrap(state.openReader(
            for: OnboardingSample.text(for: .english),
            isOnboardingSample: true
        ))
        // A single chunk finishes as soon as it starts, so the reading is completed without timers.
        viewModel.start()

        // The control test below shows this same completion path saves a real reading.
        XCTAssertEqual(history.sessions.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("history.json").path))
    }

    func testARealReadingAfterTheSampleIsStillSaved() throws {
        // Control: the same path records a real reading, so the zero above is not a broken pipeline.
        let (state, history, _) = makeAppState()

        let sample = try XCTUnwrap(state.openReader(for: "sample", isOnboardingSample: true))
        sample.start()
        XCTAssertEqual(history.sessions.count, 0)
        presenters[0].close()

        let real = try XCTUnwrap(state.openReader(for: "one"))
        real.start()
        XCTAssertEqual(history.sessions.count, 1)
    }

    func testHotkeyClipboardSampleReadWhileOnboardingIncompleteSavesNoSession() throws {
        for language in ResolvedLanguage.allCases {
            let sample = OnboardingSample.text(for: language)
            let (state, history, _) = makeAppState(
                pasteboardText: "\n\(sample)\n",
                onboardingCompleted: false
            )
            state.readClipboard()
            let viewModel = try XCTUnwrap(state.readerViewModel)
            XCTAssertTrue(viewModel.isOnboardingSample)
            viewModel.start()
            while viewModel.playbackMode == .original && viewModel.currentIndex + 1 < viewModel.tokens.count {
                XCTAssertTrue(viewModel.handleKeyCode(124, isARepeat: false))
            }
            XCTAssertEqual(viewModel.playbackMode, .originalFinished)
            XCTAssertEqual(history.sessions.count, 0)
        }
    }

    func testClipboardSampleReadAfterOnboardingCompletedRecordsSessionUnlessWindowVisible() throws {
        let sample = OnboardingSample.text(for: .english)
        let (state, history, _) = makeAppState(
            pasteboardText: sample,
            onboardingCompleted: true
        )
        state.readClipboard()
        let viewModel = try XCTUnwrap(state.readerViewModel)
        XCTAssertFalse(viewModel.isOnboardingSample)
        viewModel.start()
        while viewModel.playbackMode == .original && viewModel.currentIndex + 1 < viewModel.tokens.count {
            XCTAssertTrue(viewModel.handleKeyCode(124, isARepeat: false))
        }
        XCTAssertEqual(viewModel.playbackMode, .originalFinished)
        XCTAssertEqual(history.sessions.count, 1)
    }

    func testShouldAutoOpenOnboardingFollowsCompletionAndAppLocation() {
        XCTAssertTrue(makeAppState(onboardingCompleted: false, appLocation: .inApplications).0.shouldAutoOpenOnboarding)
        XCTAssertTrue(makeAppState(onboardingCompleted: true, appLocation: .appTranslocated).0.shouldAutoOpenOnboarding)
        XCTAssertTrue(makeAppState(onboardingCompleted: true, appLocation: .outsideApplications).0.shouldAutoOpenOnboarding)
        XCTAssertFalse(makeAppState(onboardingCompleted: true, appLocation: .inApplications).0.shouldAutoOpenOnboarding)
    }

    func testEveryOnboardingLocalizationKeyExistsInBothLanguages() throws {
        let appRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let onboardingDir = appRoot.appendingPathComponent("Sources/Onboarding", isDirectory: true)
        let catalogURL = appRoot.appendingPathComponent("Sources/Resources/Localizable.xcstrings")

        let sources = try FileManager.default.contentsOfDirectory(at: onboardingDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        XCTAssertEqual(sources.count, 3)

        let pattern = try NSRegularExpression(pattern: #""(onboarding\.[A-Za-z0-9_.]+)""#)
        var keys: Set<String> = ["menu.onboarding"]
        for file in sources {
            let text = try String(contentsOf: file, encoding: .utf8)
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in pattern.matches(in: text, range: range) {
                if let swiftRange = Range(match.range(at: 1), in: text) {
                    keys.insert(String(text[swiftRange]))
                }
            }
        }
        XCTAssertGreaterThanOrEqual(keys.count, 32)

        let data = try Data(contentsOf: catalogURL)
        let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
        for key in keys {
            let entry = try XCTUnwrap(strings[key] as? [String: Any], "Missing localization entry: \(key)")
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any], "Missing localizations: \(key)")
            for lang in ["ja", "en"] {
                let langEntry = try XCTUnwrap(localizations[lang] as? [String: Any], "Missing \(lang) for \(key)")
                let unit = try XCTUnwrap(langEntry["stringUnit"] as? [String: Any], "Missing stringUnit for \(key).\(lang)")
                let value = try XCTUnwrap(unit["value"] as? String)
                XCTAssertFalse(value.isEmpty, "Empty value for \(key).\(lang)")
            }
        }
    }
}

// MARK: - OnboardingWindowController

@MainActor
final class OnboardingWindowControllerTests: XCTestCase {
    private var fixture: OnboardingFixture?

    override func tearDown() {
        fixture?.tearDown()
        fixture = nil
        super.tearDown()
    }

    private func makeController() -> OnboardingWindowController {
        let fixture = OnboardingFixture()
        self.fixture = fixture
        let recorder = fixture.recorder
        let dependencies = OnboardingDependencies(
            location: .inApplications,
            hotkeyStatus: { nil },
            onChangeHotkey: { _, _ in },
            onSetHotkeyRecordingActive: { _ in },
            onOpenSampleReader: {},
            checkAFMAvailability: { .available },
            loginItem: fixture.loginItem,
            openApplications: {},
            onFinish: { recorder.finishes += 1 }
        )
        return OnboardingWindowController(settings: fixture.settings, dependencies: dependencies)
    }

    func testWindowIsCreatedOnceAndReused() {
        let controller = makeController()
        controller.show()
        let first = controller.window
        controller.show()

        XCTAssertNotNil(first)
        XCTAssertTrue(first === controller.window)
        controller.close()
    }

    func testFinishingClosesTheWindowAndCompletesOnboarding() throws {
        let controller = makeController()
        controller.show()
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(window.isVisible)

        try XCTUnwrap(controller.model).finish()

        XCTAssertFalse(window.isVisible)
        XCTAssertTrue(fixture?.settings.onboardingCompleted ?? false)
        XCTAssertEqual(fixture?.recorder.finishes, 1)
    }
}

final class OpenPolicyTests: XCTestCase {
    func testOpenDecisions() {
        var policy = OpenPolicy()
        XCTAssertEqual(policy.action, .read)
        for key in [\OpenPolicy.testing, \.login, \.update, \.url, \.onboarding, \.disabled] {
            var blocked = policy
            blocked[keyPath: key] = true
            XCTAssertEqual(blocked.action, .skip)
        }
        policy.reader = true
        XCTAssertEqual(policy.action, .focus)
        policy.disabled = true
        XCTAssertEqual(policy.action, .focus)
        for marker in ["ConcealedType", "TransientType"] {
            XCTAssertTrue(OpenPolicy.protected([.init("org.nspasteboard." + marker)]))
        }
        XCTAssertFalse(OpenPolicy.protected([.string]))
    }

    func testLoginEvent() {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication), targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        XCTAssertFalse(OpenPolicy.isLogin(event))
        event.setParam(.init(enumCode: OSType(keyAELaunchedAsLogInItem)), forKeyword: AEKeyword(keyAEPropData))
        XCTAssertTrue(OpenPolicy.isLogin(event))
        let data = NSAppleEventDescriptor.record()
        data.setDescriptor(.init(boolean: true), forKeyword: AEKeyword(keyAELaunchedAsLogInItem))
        event.setParam(data, forKeyword: AEKeyword(keyAEPropData))
        XCTAssertTrue(OpenPolicy.isLogin(event))
    }
}
