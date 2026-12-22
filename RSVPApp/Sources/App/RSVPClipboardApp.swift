import AppKit
import Carbon
import RSVPCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let appState = AppDelegate.makeAppState(location: .current)

    static func makeAppState(location: AppDataLocation) -> AppState {
        let updater: any AppUpdating = UpdaterPolicy.startsSparkle(
            environment: ProcessInfo.processInfo.environment,
            overrideRoot: location.overrideRoot,
            bundleIdentifier: Bundle.main.bundleIdentifier
        ) ? SparkleUpdater() : InactiveUpdater()
        guard location.overrideRoot != nil else { return AppState(updater: updater) }
        return AppState(
            settingsStore: SettingsStore(defaults: location.makeDefaults() ?? .standard),
            historyCoordinator: HistoryCoordinator(store: ReadingHistoryStore(fileURL: location.historyFileURL)),
            promptStore: PromptStore(baseDirectory: location.supportDirectory),
            noteLoader: NoteReferenceLoader(obsidianConfigURL: location.obsidianConfigURL),
            updater: updater
        )
    }

    private var receivedURL = false
    private var loginLaunch = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        loginLaunch = OpenPolicy.isLogin(NSAppleEventManager.shared().currentAppleEvent)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests host this app; they register their own shortcuts.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let event = NSAppleEventManager.shared().currentAppleEvent
        let login = loginLaunch || OpenPolicy.isLogin(event)
        let url = event?.eventID == AEEventID(kAEGetURL)
        let update = SparkleUpdater.consumeRelaunch()
        appState.start()
        guard appState.settingsStore.onboardingCompleted else { return }
        // Let AppKit dispatch the initial URL before considering an ordinary open.
        DispatchQueue.main.async { [self] in
            handleOpen(login: login, update: update, url: url || receivedURL)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        handleOpen()
        return false
    }

    private func handleOpen(login: Bool = false, update: Bool = false, url: Bool = false) {
        let policy = OpenPolicy(
            testing: ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil,
            login: login, update: update, url: url,
            onboarding: !appState.settingsStore.onboardingCompleted,
            disabled: !appState.settingsStore.readOnOpen, reader: appState.isReaderOpen
        )
        switch policy.action {
        case .skip:
            if policy.onboarding && !policy.testing && !login && !update && !url { appState.openOnboarding() }
        case .focus, .read: appState.readClipboard(onOpen: true)
        }
    }

    /// `rsvp-clipboard://read` from Raycast Quicklinks or `open`. Delivered after launch finishes.
    func application(_ application: NSApplication, open urls: [URL]) {
        receivedURL = true
        for url in urls {
            appState.handleOpenURL(url)
        }
    }

    /// The app lives in the menu bar: closing the Reader must not quit it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct RSVPClipboardApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent(appState: appDelegate.appState)
                .environment(\.locale, appDelegate.appState.settingsStore.locale)
        } label: {
            MenuBarIcon(hotkeyManager: appDelegate.appState.hotkeyManager)
                .environment(\.locale, appDelegate.appState.settingsStore.locale)
        }
        .menuBarExtraStyle(.menu)
    }
}

/// Warns in the menu bar itself when the shortcut could not be registered.
struct MenuBarIcon: View {
    let hotkeyManager: GlobalHotkeyManager

    var body: some View {
        if case .failed = hotkeyManager.registrationStatus {
            Image(systemName: "exclamationmark.triangle.fill")
                .accessibilityLabel(Text("menu.a11y.hotkeyFailed"))
        } else {
            Image(systemName: "text.book.closed")
                .accessibilityLabel(Text("menu.a11y.title"))
        }
    }
}

struct MenuBarContent: View {
    let appState: AppState

    private var hotkeyManager: GlobalHotkeyManager { appState.hotkeyManager }

    var body: some View {
        // Always usable, even when the shortcut could not be registered.
        Button("menu.readClipboard") {
            appState.readClipboard()
        }
        .keyboardShortcutIfAvailable(HotkeyDisplay.shortcut(
            keyCode: hotkeyManager.keyCode,
            carbonModifiers: hotkeyManager.carbonModifiers
        ))
        Button("menu.openFile") {
            appState.openNoteFile()
        }
        .keyboardShortcut("o")

        if case let .failed(status)? = hotkeyManager.registrationStatus {
            Divider()
            Text(String(
                format: String(localized: "menu.hotkey.failed", bundle: appState.localizedBundle),
                HotkeyFormatter.text(
                    keyCode: hotkeyManager.keyCode,
                    carbonModifiers: hotkeyManager.carbonModifiers
                )
            ))
            Text(String(format: String(localized: "menu.hotkey.failedDetail", bundle: appState.localizedBundle), Int(status)))
        }

        Divider()
        Button("menu.history") {
            appState.openHistory()
        }
        Button("menu.settings") {
            appState.openSettings()
        }
        .keyboardShortcut(",")
        if appState.updater.isActive {
            Button("menu.checkForUpdates") {
                appState.checkForUpdates()
            }
        }
        Button("menu.onboarding") {
            appState.openOnboarding()
        }

        Divider()
        Button("menu.quit") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

extension View {
    @ViewBuilder
    func keyboardShortcutIfAvailable(_ shortcut: KeyboardShortcut?) -> some View {
        if let shortcut {
            keyboardShortcut(shortcut)
        } else {
            self
        }
    }
}

/// Turns the configured Carbon shortcut into what the menu displays.
enum HotkeyDisplay {
    private static let letters: [UInt32: Character] = [
        0: "a", 11: "b", 8: "c", 2: "d", 14: "e", 3: "f", 5: "g", 4: "h", 34: "i", 38: "j",
        40: "k", 37: "l", 46: "m", 45: "n", 31: "o", 35: "p", 12: "q", 15: "r", 1: "s", 17: "t",
        32: "u", 9: "v", 13: "w", 7: "x", 16: "y", 6: "z",
        18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9", 29: "0",
    ]

    static func eventModifiers(carbonModifiers: UInt32) -> SwiftUI.EventModifiers {
        var modifiers: SwiftUI.EventModifiers = []
        if carbonModifiers & UInt32(controlKey) != 0 { modifiers.insert(.control) }
        if carbonModifiers & UInt32(optionKey) != 0 { modifiers.insert(.option) }
        if carbonModifiers & UInt32(shiftKey) != 0 { modifiers.insert(.shift) }
        if carbonModifiers & UInt32(cmdKey) != 0 { modifiers.insert(.command) }
        return modifiers
    }

    /// `nil` for keys without a printable character (function keys and so on).
    static func shortcut(keyCode: UInt32, carbonModifiers: UInt32) -> KeyboardShortcut? {
        guard let character = letters[keyCode] else { return nil }
        return KeyboardShortcut(
            KeyEquivalent(character),
            modifiers: eventModifiers(carbonModifiers: carbonModifiers)
        )
    }

    /// Human readable form, delegating to `HotkeyFormatter`.
    static func text(keyCode: UInt32, carbonModifiers: UInt32) -> String {
        HotkeyFormatter.text(keyCode: keyCode, carbonModifiers: carbonModifiers)
    }
}

struct OpenPolicy {
    enum Action { case skip, focus, read }
    var testing = false, login = false, update = false, url = false
    var onboarding = false, disabled = false, reader = false

    var action: Action {
        if testing || login || update || url || onboarding { return .skip }
        if reader { return .focus }
        return disabled ? .skip : .read
    }

    static func protected(_ types: [NSPasteboard.PasteboardType]) -> Bool {
        types.contains { ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"].contains($0.rawValue) }
    }

    static func isLogin(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventID == AEEventID(kAEOpenApplication) else { return false }
        let key = AEKeyword(keyAELaunchedAsLogInItem)
        let data = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))
        return event.paramDescriptor(forKeyword: key) != nil
            || data?.forKeyword(key) != nil || data?.enumCodeValue == key
    }
}
