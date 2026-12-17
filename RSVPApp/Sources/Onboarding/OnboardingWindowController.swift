import AppKit
import RSVPCore
import SwiftUI

/// Everything the onboarding window needs from the app. Each callback is a seam the app wires up,
/// so the controller holds no reference to `AppState`.
struct OnboardingDependencies {
    let location: AppInstallLocation
    let hotkeyStatus: () -> HotkeyRegistrationStatus?
    let onChangeHotkey: (UInt32, UInt32) -> Void
    let onSetHotkeyRecordingActive: (Bool) -> Void
    let onOpenSampleReader: () -> Void
    let checkAFMAvailability: @MainActor () async -> ProviderAvailability
    let loginItem: any LoginItemControlling
    let openApplications: @MainActor () -> Void
    /// Called after the window has closed and onboarding is marked complete.
    let onFinish: () -> Void
}

/// Owns the one onboarding window. It is built on first `show()`, reused afterwards, and closed
/// when the user finishes. Finishing sets `settings.onboardingCompleted` through the model.
@MainActor
final class OnboardingWindowController {
    static let defaultContentSize = NSSize(width: 600, height: 560)

    private let settings: SettingsStore
    private let dependencies: OnboardingDependencies
    /// Created together with the window, on first `show()`.
    private(set) var model: OnboardingModel?
    /// The single window, reused by later `show()` calls.
    private(set) var window: NSWindow?

    init(settings: SettingsStore, dependencies: OnboardingDependencies) {
        self.settings = settings
        self.dependencies = dependencies
    }

    /// Shows the window, creating it on first use. The title follows the in-app language.
    func show() {
        let window = window ?? makeWindow()
        self.window = window
        window.title = String(
            localized: "onboarding.window.title",
            bundle: SettingsPresentation.bundle(for: settings.resolvedLanguage())
        )
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Closes the window if it is open. The window object stays for the next `show()`.
    func close() {
        window?.close()
    }

    private func makeWindow() -> NSWindow {
        let model = OnboardingModel(
            settings: settings,
            location: dependencies.location,
            hotkeyStatus: dependencies.hotkeyStatus,
            onChangeHotkey: dependencies.onChangeHotkey,
            onSetHotkeyRecordingActive: dependencies.onSetHotkeyRecordingActive,
            onOpenSampleReader: dependencies.onOpenSampleReader,
            checkAFMAvailability: dependencies.checkAFMAvailability,
            loginItem: dependencies.loginItem,
            openApplications: dependencies.openApplications,
            onFinish: { [weak self] in
                self?.close()
                self?.dependencies.onFinish()
            }
        )
        self.model = model

        let hosting = NSHostingController(rootView: OnboardingView(model: model))
        hosting.sizingOptions = []

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultContentSize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hosting
        window.setContentSize(Self.defaultContentSize)
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}
