import RSVPCore
import ServiceManagement
import SwiftUI

/// Work the Settings screen hands to other layers: applying the shortcut, and the history actions.
struct SettingsActions {
    /// Called after the store holds the new shortcut. The app registers it and reports the result through `hotkeyStatus`.
    let changeHotkey: (UInt32, UInt32) -> Void
    let exportHistoryCSV: () -> Void
    let deleteAllHistory: () -> Void
    var setHotkeyRecordingActive: (Bool) -> Void = { _ in }
}

/// Version information from the app bundle.
struct AppInfo: Equatable {
    let version: String
    let build: String

    static var current: AppInfo {
        let info = Bundle.main.infoDictionary
        return AppInfo(
            version: info?["CFBundleShortVersionString"] as? String ?? "-",
            build: info?["CFBundleVersion"] as? String ?? "-"
        )
    }
}

enum SettingsLinks {
    static let githubReleases = URL(string: "https://github.com/Aki2022/rsvp/releases")!
}

/// The Phase 1 Settings screen: seven sections, and nothing beyond them.
struct SettingsView: View {
    @Bindable var settings: SettingsStore
    let loginItem: any LoginItemControlling
    /// Read on each redraw, so a failed registration appears while the window is open.
    let hotkeyStatus: @MainActor () -> HotkeyRegistrationStatus?
    let promptModel: PromptEditorModel
    /// Availability per provider. `refreshAvailability` re-checks them on appear and on request.
    let availability: [AIProviderKind: ProviderAvailability]
    let refreshAvailability: (@MainActor () async -> [AIProviderKind: ProviderAvailability])?
    let actions: SettingsActions
    var updater: any AppUpdating = InactiveUpdater()
    var appInfo: AppInfo = .current

    var body: some View {
        TabView {
            ReadingSettingsTab(settings: settings)
                .tabItem { Label("settings.tab.reading", systemImage: "book") }
            LaunchSettingsTab(
                settings: settings,
                loginItem: loginItem,
                hotkeyStatus: hotkeyStatus,
                changeHotkey: actions.changeHotkey,
                setHotkeyRecordingActive: actions.setHotkeyRecordingActive
            )
            .tabItem { Label("settings.tab.launch", systemImage: "power") }
            LanguageSettingsTab(settings: settings)
                .tabItem { Label("settings.tab.language", systemImage: "globe") }
            AISettingsTab(
                settings: settings,
                availability: availability,
                refresh: refreshAvailability
            )
            .tabItem { Label("settings.tab.ai", systemImage: "sparkles") }
            PromptSettingsTab(prompts: promptModel)
                .tabItem { Label("settings.tab.prompts", systemImage: "text.quote") }
            HistorySettingsTab(actions: actions, metrics: settings.metrics)
                .tabItem { Label("settings.tab.history", systemImage: "clock.arrow.circlepath") }
            AboutSettingsTab(appInfo: appInfo, updater: updater)
                .tabItem { Label("settings.tab.about", systemImage: "info.circle") }
        }
        .environment(\.locale, settings.locale)
        .frame(minWidth: 640, minHeight: 520)
    }
}

// MARK: - Reading

private struct ReadingSettingsTab: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        Form {
            Section("settings.reading.section") {
                LabeledContent("settings.reading.speed") {
                    HStack(spacing: 8) {
                        Text(verbatim: "\(settings.initialWPM) WPM")
                            .monospacedDigit()
                        Stepper(
                            "settings.reading.speed",
                            value: $settings.initialWPM,
                            in: ReadingTiming.minimumWordsPerMinute...ReadingTiming.maximumWordsPerMinute,
                            step: ReadingTiming.speedStep
                        )
                        .labelsHidden()
                    }
                }

                Toggle("settings.reading.speech", isOn: $settings.speechEnabled)
                Text("settings.reading.speech.note")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                LabeledContent("settings.reading.fontSize") {
                    HStack(spacing: 8) {
                        Text(verbatim: SettingsPresentation.fontSizeText(settings.fontSize))
                            .monospacedDigit()
                            .accessibilityHidden(true)
                        Slider(
                            value: $settings.fontSize,
                            in: ReaderAppearance.minimumFontSize...ReaderAppearance.defaultMaximumFontSize,
                            step: 1
                        )
                        .frame(width: 220)
                        .accessibilityLabel(Text("settings.reading.fontSize"))
                        .accessibilityValue(Text(verbatim: SettingsPresentation.fontSizeText(settings.fontSize)))
                    }
                }

                Picker("settings.reading.theme", selection: $settings.theme) {
                    ForEach(ReaderTheme.allCases, id: \.self) { theme in
                        Text(LocalizedStringKey(SettingsPresentation.themeKey(theme))).tag(theme)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Launch

private struct LaunchSettingsTab: View {
    @Bindable var settings: SettingsStore
    let loginItem: any LoginItemControlling
    let hotkeyStatus: @MainActor () -> HotkeyRegistrationStatus?
    let changeHotkey: (UInt32, UInt32) -> Void
    let setHotkeyRecordingActive: (Bool) -> Void

    @State private var loginEnabled = false
    @State private var requiresApproval = false
    @State private var loginFailed = false

    var body: some View {
        Form {
            Section("settings.launch.hotkey.section") {
                HotkeyRecorderView(
                    keyCode: settings.hotkeyKeyCode,
                    carbonModifiers: settings.hotkeyModifiers,
                    registrationStatus: hotkeyStatus(),
                    onChange: { keyCode, modifiers in
                        settings.hotkeyKeyCode = keyCode
                        settings.hotkeyModifiers = modifiers
                        changeHotkey(keyCode, modifiers)
                    },
                    onRecordingChanged: setHotkeyRecordingActive
                )
            }

            Section("settings.launch.section") {
                Toggle("settings.launch.readOnOpen", isOn: $settings.readOnOpen)
                Toggle("settings.launch.loginItem", isOn: Binding(
                    get: { loginEnabled },
                    set: { setLoginItem($0) }
                ))

                if requiresApproval {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("settings.launch.requiresApproval")
                            .font(.callout)
                        Button("notice.openSettings") {
                            SMAppService.openSystemSettingsLoginItems()
                        }
                    }
                }

                if loginFailed {
                    Text("settings.launch.error")
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refreshLoginItem)
    }

    private func setLoginItem(_ enabled: Bool) {
        do {
            try loginItem.setEnabled(enabled)
            loginFailed = false
        } catch {
            loginFailed = true
        }
        refreshLoginItem()
    }

    private func refreshLoginItem() {
        loginEnabled = loginItem.isEnabled
        requiresApproval = loginItem.requiresApproval
    }
}

// MARK: - Language

private struct LanguageSettingsTab: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        Form {
            Section {
                Picker("settings.language.title", selection: $settings.appLanguage) {
                    ForEach(AppLanguage.allCases, id: \.self) { language in
                        Text(LocalizedStringKey(SettingsPresentation.languageKey(language))).tag(language)
                    }
                }
                .pickerStyle(.inline)

                Text("settings.language.note")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - AI

private struct AISettingsTab: View {
    @Bindable var settings: SettingsStore
    let availability: [AIProviderKind: ProviderAvailability]
    let refresh: (@MainActor () async -> [AIProviderKind: ProviderAvailability])?
    var cloudEntitled: Bool = LiveAFMBackend.hasPrivateCloudComputeEntitlement()

    @State private var refreshed: [AIProviderKind: ProviderAvailability]?

    var body: some View {
        Form {
            Section("settings.ai.provider.section") {
                Picker("settings.ai.provider.title", selection: $settings.selectedProvider) {
                    ForEach(AIProviderKind.allCases, id: \.self) { kind in
                        Text(LocalizedStringKey(SettingsPresentation.providerNameKey(kind))).tag(kind)
                    }
                }

                ForEach(AIProviderKind.allCases, id: \.self) { kind in
                    AvailabilityRow(kind: kind, availability: (refreshed ?? availability)[kind])
                }

                let statuses = refreshed ?? availability
                if case .unavailable? = statuses[settings.selectedProvider],
                   let alternative = AIProviderKind.allCases.first(where: { statuses[$0] == .available }) {
                    VStack(alignment: .leading) {
                        Text("settings.ai.switch.reason")
                        if alternative != .appleFoundationModels {
                            Text("settings.ai.switch.external").font(.callout)
                        }
                        Button {
                            settings.selectedProvider = alternative
                        } label: {
                            let bundle = SettingsPresentation.bundle(for: settings.resolvedLanguage())
                            let key = String.LocalizationValue(SettingsPresentation.providerNameKey(alternative))
                            Text(String(format: String(localized: "settings.ai.switch.button", bundle: bundle),
                                        String(localized: key, bundle: bundle)))
                        }
                    }
                }

                if let refresh {
                    Button("settings.ai.recheck") {
                        Task { refreshed = await refresh() }
                    }
                }
            }

            Section("settings.ai.cloud.section") {
                Toggle("settings.ai.cloud.toggle", isOn: $settings.cloudModelEnabled)
                    .disabled(!cloudEntitled)
                Text("settings.ai.cloud.note")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                if !cloudEntitled {
                    Text("settings.ai.cloud.unentitledNote")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if settings.cloudConsentGranted {
                    Label("settings.ai.consent.granted", systemImage: "checkmark.seal")
                        .foregroundStyle(.secondary)
                } else {
                    Text("settings.ai.consent.explain")
                        .font(.callout)
                    Button("settings.ai.consent.button") {
                        settings.cloudConsentGranted = true
                    }
                    .disabled(!cloudEntitled)
                }
            }

            Section("settings.ai.destination.section") {
                ForEach(AIProviderKind.allCases, id: \.self) { kind in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(LocalizedStringKey(SettingsPresentation.providerNameKey(kind)))
                            .bold()
                        ForEach(SettingsPresentation.destinationKeys(kind), id: \.self) { key in
                            Text(LocalizedStringKey(key))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("settings.ai.cli.section") {
                TextField(
                    "settings.ai.path.claude",
                    text: $settings.claudeCLIPath,
                    prompt: Text("settings.ai.path.placeholder")
                )
                TextField(
                    "settings.ai.path.codex",
                    text: $settings.codexCLIPath,
                    prompt: Text("settings.ai.path.placeholder")
                )
            }

            if settings.selectedProvider == .codex {
                Section {
                    Label {
                        Text("settings.ai.codex.risk")
                            .font(.callout)
                    } icon: {
                        Image(systemName: "exclamationmark.shield.fill")
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task(id: settings.resolvedLanguage()) {
            if let refresh {
                refreshed = await refresh()
            }
        }
    }
}

private struct AvailabilityRow: View {
    let kind: AIProviderKind
    let availability: ProviderAvailability?

    var body: some View {
        HStack(alignment: .top) {
            Text(LocalizedStringKey(SettingsPresentation.providerNameKey(kind)))
            Spacer()
            switch availability {
            case .available?:
                Label("settings.ai.status.available", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case let .unavailable(reason)?:
                VStack(alignment: .trailing, spacing: 2) {
                    Label("settings.ai.status.unavailable", systemImage: "xmark.circle")
                        .foregroundStyle(.orange)
                    Text(verbatim: reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            case nil:
                Text("settings.ai.status.checking")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Prompts

private struct PromptSettingsTab: View {
    @Bindable var prompts: PromptEditorModel
    @State private var confirmReset = false

    var body: some View {
        Form {
            if prompts.showsMigrationNotice {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label {
                            Text("settings.prompt.migration.title")
                                .bold()
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                        Text("settings.prompt.migration.message")
                            .font(.callout)
                        ForEach(prompts.migrationWarningFeatures, id: \.self) { feature in
                            Text(LocalizedStringKey(SettingsPresentation.featureKey(feature)))
                                .font(.callout)
                        }
                        Button("settings.prompt.migration.dismiss") {
                            prompts.dismissMigrationNotice()
                        }
                    }
                }
            }

            Section {
                Picker("settings.prompt.language", selection: languageBinding) {
                    ForEach(ResolvedLanguage.allCases, id: \.self) { language in
                        Text(LocalizedStringKey(SettingsPresentation.resolvedLanguageKey(language))).tag(language)
                    }
                }
                Picker("settings.prompt.feature", selection: featureBinding) {
                    ForEach(PromptFeature.allCases, id: \.self) { feature in
                        Text(LocalizedStringKey(SettingsPresentation.featureKey(feature))).tag(feature)
                    }
                }
            }

            Section("settings.prompt.editor.section") {
                switch prompts.state {
                case .loaded:
                    TextEditor(text: $prompts.draft)
                        .font(.body)
                        .frame(minHeight: 200)
                    Text("settings.prompt.note")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                case let .failed(error):
                    Label {
                        Text(LocalizedStringKey(SettingsPresentation.promptErrorKey(error)))
                            .font(.callout)
                    } icon: {
                        Image(systemName: "exclamationmark.octagon.fill")
                            .foregroundStyle(.red)
                    }
                }

                HStack {
                    Button("settings.prompt.save") {
                        prompts.save()
                    }
                    .disabled(!prompts.canSave)

                    Button("settings.prompt.reset") {
                        if case .loaded = prompts.state {
                            confirmReset = true
                        } else {
                            prompts.resetToDefault()
                        }
                    }

                    Spacer()

                    if prompts.saveFailed {
                        Text("settings.prompt.saveFailed")
                            .foregroundStyle(.red)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "settings.prompt.reset.confirm.title",
            isPresented: $confirmReset,
            titleVisibility: .visible
        ) {
            Button("settings.prompt.reset.confirm.button", role: .destructive) {
                prompts.resetToDefault()
            }
            Button("common.cancel", role: .cancel) {}
        } message: {
            Text("settings.prompt.reset.confirm.message")
        }
    }

    private var languageBinding: Binding<ResolvedLanguage> {
        Binding(
            get: { prompts.language },
            set: { prompts.select(language: $0, feature: prompts.feature) }
        )
    }

    private var featureBinding: Binding<PromptFeature> {
        Binding(
            get: { prompts.feature },
            set: { prompts.select(language: prompts.language, feature: $0) }
        )
    }
}

// MARK: - History

private struct HistorySettingsTab: View {
    let actions: SettingsActions
    let metrics: LocalMetrics
    @State private var confirmDelete = false

    var body: some View {
        Form {
            Section {
                Text("settings.history.note")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("settings.history.export") {
                    actions.exportHistoryCSV()
                }
                Button("settings.history.deleteAll", role: .destructive) {
                    confirmDelete = true
                }
            }
            Section("metrics.title") {
                Text("metrics.notice").font(.callout)
                Toggle("metrics.enable", isOn: Binding(
                    get: { metrics.enabled },
                    set: { metrics.setEnabled($0) }
                ))
                if metrics.enabled {
                    let counts = metrics.total
                    LabeledContent("metrics.readings", value: String(counts.readings))
                    LabeledContent("metrics.spoken", value: String(counts.spoken))
                    LabeledContent("metrics.quiz", value: "\(counts.correct) / \(counts.questions)")
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "settings.history.delete.title",
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button("settings.history.delete.confirm", role: .destructive) {
                actions.deleteAllHistory()
            }
            Button("common.cancel", role: .cancel) {}
        } message: {
            Text("settings.history.delete.message")
        }
    }
}

// MARK: - About

private struct AboutSettingsTab: View {
    let appInfo: AppInfo
    let updater: any AppUpdating
    @State private var automaticChecks = false
    @State private var earlyUpdates = false

    var body: some View {
        Form {
            if updater.isActive {
                Section("settings.update.section") {
                    Toggle("settings.update.automatic", isOn: Binding(
                        get: { automaticChecks },
                        set: { automaticChecks = $0; updater.automaticallyChecksForUpdates = $0 }
                    ))
                    Toggle("settings.update.early", isOn: Binding(
                        get: { earlyUpdates },
                        set: { earlyUpdates = $0; updater.receivesEarlyUpdates = $0 }
                    ))
                    Text("settings.update.disclosure")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("menu.checkForUpdates") {
                        updater.checkForUpdates()
                    }
                }
                .onAppear {
                    automaticChecks = updater.automaticallyChecksForUpdates
                    earlyUpdates = updater.receivesEarlyUpdates
                }
            }

            Section {
                LabeledContent("settings.about.version") {
                    Text(verbatim: appInfo.version)
                        .monospacedDigit()
                }
                LabeledContent("settings.about.build") {
                    Text(verbatim: appInfo.build)
                        .monospacedDigit()
                }
                Link("settings.about.releases", destination: SettingsLinks.githubReleases)
            }

            Section("settings.about.uninstall.section") {
                Text("settings.about.uninstall.step1")
                Text("settings.about.uninstall.step2")
                Text("settings.about.uninstall.step3")
                Text(verbatim: "defaults delete com.rsvpclipboard.app")
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                Text("settings.about.uninstall.step4")
            }
        }
        .formStyle(.grouped)
    }
}
