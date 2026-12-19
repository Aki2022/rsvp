import AppKit
import Observation
import RSVPCore
import ServiceManagement
import SwiftUI

/// The five onboarding steps, in order. The install-location warning is a banner, not a step.
enum OnboardingStep: Int, CaseIterable, Sendable {
    case overview
    case shortcut
    case sample
    case aiCheck
    case launch

    var next: OnboardingStep? { OnboardingStep(rawValue: rawValue + 1) }
    var previous: OnboardingStep? { OnboardingStep(rawValue: rawValue - 1) }

    /// Catalog key for the step title.
    var titleKey: String {
        switch self {
        case .overview: "onboarding.overview.title"
        case .shortcut: "onboarding.shortcut.title"
        case .sample: "onboarding.sample.title"
        case .aiCheck: "onboarding.ai.title"
        case .launch: "onboarding.launch.title"
        }
    }
}

/// The practice passage. It is not catalog copy: it is the text the Reader reads, in the app's language.
enum OnboardingSample {
    static func text(for language: ResolvedLanguage) -> String {
        switch language {
        case .japanese:
            "RSVP Clipboard は、文章を一語ずつ同じ場所に表示して読むための道具です。目を大きく動かさずに、読む速さを少しずつ上げられます。"
        case .english:
            "RSVP Clipboard shows text one phrase at a time in the same spot, so your eyes stay still. Raise the speed a little at a time as you get comfortable."
        }
    }

    static func matches(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return ResolvedLanguage.allCases.contains { self.text(for: $0) == trimmed }
    }
}

/// What step 3 tells the user to do to start the practice reading.
enum OnboardingSampleInstruction: Equatable {
    /// Copy the text, then press the global shortcut.
    case pressShortcut
    /// The shortcut could not be registered, so it would do nothing: use the button or the menu bar item.
    case useButtonOrMenu
}

/// The state of the Apple Foundation Models check on step 4.
enum AFMCheckState: Equatable {
    case idle
    case checking
    case finished(ProviderAvailability)
}

/// Step transitions, the AI check, the login item and completion. Every outside effect is injected,
/// so the tests never open a real window, query a live model or change a real login item.
@MainActor
@Observable
final class OnboardingModel {
    let settings: SettingsStore
    let location: AppInstallLocation

    private(set) var step: OnboardingStep = .overview
    /// Set by "Continue anyway": the banner is hidden for this session of onboarding.
    private(set) var continuedWithoutMoving = false
    private(set) var afmState: AFMCheckState = .idle
    private(set) var launchAtLoginEnabled = false
    private(set) var launchAtLoginRequiresApproval = false
    /// A login item change failed. The message is generic, so no system error text reaches the screen.
    private(set) var launchAtLoginFailed = false

    @ObservationIgnored private let hotkeyStatusProvider: () -> HotkeyRegistrationStatus?
    @ObservationIgnored private let onChangeHotkey: (UInt32, UInt32) -> Void
    @ObservationIgnored private let onSetHotkeyRecordingActive: (Bool) -> Void
    @ObservationIgnored private let onOpenSampleReader: () -> Void
    @ObservationIgnored private let checkAFMAvailability: @MainActor () async -> ProviderAvailability
    @ObservationIgnored private let loginItem: any LoginItemControlling
    @ObservationIgnored private let openApplicationsFolder: @MainActor () -> Void
    @ObservationIgnored private let onFinish: () -> Void
    /// Each AFM check gets a number. A result from an earlier check is dropped if a newer one started.
    @ObservationIgnored private var afmGeneration = 0

    init(
        settings: SettingsStore,
        location: AppInstallLocation,
        hotkeyStatus: @escaping () -> HotkeyRegistrationStatus? = { nil },
        onChangeHotkey: @escaping (UInt32, UInt32) -> Void = { _, _ in },
        onSetHotkeyRecordingActive: @escaping (Bool) -> Void = { _ in },
        onOpenSampleReader: @escaping () -> Void = {},
        checkAFMAvailability: @escaping @MainActor () async -> ProviderAvailability,
        loginItem: any LoginItemControlling,
        openApplications: @escaping @MainActor () -> Void = { AppLocationChecker.openApplicationsFolder() },
        onFinish: @escaping () -> Void = {}
    ) {
        self.settings = settings
        self.location = location
        self.hotkeyStatusProvider = hotkeyStatus
        self.onChangeHotkey = onChangeHotkey
        self.onSetHotkeyRecordingActive = onSetHotkeyRecordingActive
        self.onOpenSampleReader = onOpenSampleReader
        self.checkAFMAvailability = checkAFMAvailability
        self.loginItem = loginItem
        self.openApplicationsFolder = openApplications
        self.onFinish = onFinish
        refreshLaunchAtLogin()
    }

    // MARK: Derived state

    /// Shown while the app is outside `/Applications` and the user has not chosen to continue anyway.
    var showsLocationWarning: Bool {
        location != .inApplications && !continuedWithoutMoving
    }

    var canGoBack: Bool { step.previous != nil }
    var isLastStep: Bool { step.next == nil }

    var shortcutText: String {
        HotkeyFormatter.text(keyCode: settings.hotkeyKeyCode, carbonModifiers: settings.hotkeyModifiers)
    }

    var hotkeyRegistrationStatus: HotkeyRegistrationStatus? {
        hotkeyStatusProvider()
    }

    var sampleText: String {
        OnboardingSample.text(for: settings.resolvedLanguage())
    }

    /// Step 3 never tells the user to press a shortcut that is known not to be registered.
    /// An unknown status (nothing registered yet) keeps the normal instruction.
    var sampleInstruction: OnboardingSampleInstruction {
        if case .failed? = hotkeyRegistrationStatus { return .useButtonOrMenu }
        return .pressShortcut
    }

    // MARK: Steps

    func advance() {
        guard let next = step.next else { return }
        step = next
    }

    func goBack() {
        guard let previous = step.previous else { return }
        step = previous
    }

    func continueWithoutMoving() {
        continuedWithoutMoving = true
    }

    func openApplications() {
        openApplicationsFolder()
    }

    // MARK: Shortcut

    /// Stores the shortcut first, then hands it to the app to register, as the Settings screen does.
    func changeHotkey(_ keyCode: UInt32, _ carbonModifiers: UInt32) {
        settings.hotkeyKeyCode = keyCode
        settings.hotkeyModifiers = carbonModifiers
        onChangeHotkey(keyCode, carbonModifiers)
    }

    func setHotkeyRecordingActive(_ isRecording: Bool) {
        onSetHotkeyRecordingActive(isRecording)
    }

    // MARK: Sample

    /// Opens the practice passage in the Reader. Onboarding does not finish, so the user can still go on.
    func openSampleReader() {
        onOpenSampleReader()
    }

    // MARK: AI check

    /// Runs the Apple Foundation Models check. Called on entering step 4 and by "Check again".
    func performAFMCheck() async {
        afmGeneration += 1
        let generation = afmGeneration
        afmState = .checking
        let result = await checkAFMAvailability()
        guard generation == afmGeneration else { return }
        afmState = .finished(result)
    }

    // MARK: Launch at login

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try loginItem.setEnabled(enabled)
            launchAtLoginFailed = false
        } catch {
            launchAtLoginFailed = true
        }
        refreshLaunchAtLogin()
    }

    private func refreshLaunchAtLogin() {
        launchAtLoginEnabled = loginItem.isEnabled
        launchAtLoginRequiresApproval = loginItem.requiresApproval
    }

    // MARK: Completion

    func finish() {
        settings.onboardingCompleted = true
        onFinish()
    }
}

// MARK: - View

/// The onboarding screen. All copy comes from the `onboarding.*` catalog keys, or from the existing
/// Settings keys where the wording is the same.
struct OnboardingView: View {
    let model: OnboardingModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.showsLocationWarning {
                locationBanner
                Divider()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(verbatim: "\(model.step.rawValue + 1) / \(OnboardingStep.allCases.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(LocalizedStringKey(model.step.titleKey))
                        .font(.title2.bold())
                    stepContent
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }

            Divider()
            footer
        }
        .frame(minWidth: 560, minHeight: 500)
        .environment(\.locale, model.settings.locale)
        .task(id: model.step) {
            if model.step == .aiCheck {
                await model.performAFMCheck()
            }
        }
    }

    // MARK: Banner

    private var locationBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("onboarding.location.title")
                        .font(.headline)
                    Text("onboarding.location.body")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 12) {
                Button("onboarding.location.openApplications") {
                    model.openApplications()
                }
                Button("onboarding.location.continueAnyway") {
                    model.continueWithoutMoving()
                }
                .help(Text("onboarding.location.continueAnyway.hint"))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.08))
    }

    // MARK: Steps

    @ViewBuilder
    private var stepContent: some View {
        switch model.step {
        case .overview:
            Text("onboarding.overview.body")
                .fixedSize(horizontal: false, vertical: true)
        case .shortcut:
            shortcutStep
        case .sample:
            sampleStep
        case .aiCheck:
            aiStep
        case .launch:
            launchStep
        }
    }

    private var shortcutStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("onboarding.shortcut.body")
                .fixedSize(horizontal: false, vertical: true)
            Text("onboarding.shortcut.current")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HotkeyRecorderView(
                keyCode: model.settings.hotkeyKeyCode,
                carbonModifiers: model.settings.hotkeyModifiers,
                registrationStatus: model.hotkeyRegistrationStatus,
                onChange: { keyCode, modifiers in
                    model.changeHotkey(keyCode, modifiers)
                },
                onRecordingChanged: { isRecording in
                    model.setHotkeyRecordingActive(isRecording)
                }
            )
        }
    }

    private var sampleStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("onboarding.sample.step.copy")
                switch model.sampleInstruction {
                case .pressShortcut:
                    Text("onboarding.sample.step.hotkey")
                    Text(verbatim: model.shortcutText)
                        .font(.system(.body, design: .monospaced).bold())
                        .padding(.leading, 18)
                case .useButtonOrMenu:
                    Text("onboarding.sample.step.noHotkey")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text(verbatim: model.sampleText)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                Text("onboarding.clipboard.title")
                    .font(.headline)
                Text("onboarding.clipboard.body")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("onboarding.sample.notSaved")
                .font(.callout)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Button("onboarding.sample.openReader") {
                    model.openSampleReader()
                }
                if model.sampleInstruction == .pressShortcut {
                    Text("onboarding.sample.openReader.hint")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var aiStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.afmState {
            case .idle, .checking:
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("onboarding.ai.checking")
                }
            case let .finished(.available):
                Label {
                    Text("onboarding.ai.available")
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            case let .finished(.unavailable(reason)):
                VStack(alignment: .leading, spacing: 8) {
                    Label {
                        Text("onboarding.ai.unavailable")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    Text(verbatim: reason)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("onboarding.ai.remediation")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Button("onboarding.ai.retry") {
                Task { await model.performAFMCheck() }
            }
            .disabled(model.afmState == .checking)

            Text("onboarding.ai.otherProviders")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var launchStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("onboarding.launch.body")
                .fixedSize(horizontal: false, vertical: true)

            Toggle("settings.launch.loginItem", isOn: Binding(
                get: { model.launchAtLoginEnabled },
                set: { model.setLaunchAtLogin($0) }
            ))

            if model.launchAtLoginRequiresApproval {
                VStack(alignment: .leading, spacing: 6) {
                    Text("settings.launch.requiresApproval")
                        .font(.callout)
                    Button("notice.openSettings") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                }
            }

            if model.launchAtLoginFailed {
                Text("settings.launch.error")
                    .foregroundStyle(.red)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            if model.canGoBack {
                Button("onboarding.back") {
                    model.goBack()
                }
            }
            Spacer()
            if model.isLastStep {
                Button("onboarding.finish") {
                    model.finish()
                }
                .keyboardShortcut(.defaultAction)
            } else {
                Button("onboarding.next") {
                    model.advance()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
    }
}
