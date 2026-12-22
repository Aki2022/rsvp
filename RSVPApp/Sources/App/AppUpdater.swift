import Foundation
import Sparkle

/// What the menu and Settings need from the update mechanism, so tests and test builds can use
/// an updater that never touches the network or the owner's update settings.
@MainActor
protocol AppUpdating: AnyObject {
    /// False when this build does not check for updates at all (unit tests, UI smoke builds).
    var isActive: Bool { get }
    var automaticallyChecksForUpdates: Bool { get set }
    /// Also accept builds published on the early channel (the owner's Mac gets them first).
    var receivesEarlyUpdates: Bool { get set }
    /// "Check for Updates…": shows Sparkle's own progress and result windows.
    func checkForUpdates()
}

/// Where the appcast lives: GitHub's redirect to the newest release's asset.
enum UpdateFeed {
    static let url = URL(string: "https://github.com/Aki2022/rsvp/releases/latest/download/appcast.xml")!
}

enum UpdaterPolicy {
    static let earlyChannel = "early"

    static let ownerBundleIdentifier = "com.rsvpclipboard.app"

    /// Sparkle runs only in the real app. Unit tests host the app, and UI smoke builds point at their
    /// own data folder while keeping the owner's bundle ID, so Sparkle would write into the owner's
    /// update settings and contact GitHub. The update test builds with its own bundle ID, so its
    /// Sparkle settings are separate and it may run Sparkle against a local feed.
    static func startsSparkle(environment: [String: String], overrideRoot: URL?, bundleIdentifier: String?) -> Bool {
        guard environment["XCTestConfigurationFilePath"] == nil else { return false }
        return overrideRoot == nil || bundleIdentifier != ownerBundleIdentifier
    }

    static func allowedChannels(receivesEarly: Bool) -> Set<String> {
        receivesEarly ? [earlyChannel] : []
    }
}

/// Keeps the toggles in memory and never checks.
@MainActor
final class InactiveUpdater: AppUpdating {
    let isActive = false
    var automaticallyChecksForUpdates = false
    var receivesEarlyUpdates = false
    func checkForUpdates() {}
}

/// Sparkle's standard updater. The feed URL, public key and daily interval come from Info.plist;
/// Sparkle itself asks before the first automatic check and stores that choice.
@MainActor
final class SparkleUpdater: NSObject, AppUpdating, SPUUpdaterDelegate {
    nonisolated static let earlyDefaultsKey = "rsvp.update.receivesEarly"

    private static let relaunchKey = "rsvp.update.relaunch"

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        AppDataLocation.current.makeDefaults()?.set(true, forKey: Self.relaunchKey)
    }

    static func consumeRelaunch() -> Bool {
        let defaults = AppDataLocation.current.makeDefaults()
        guard defaults?.bool(forKey: relaunchKey) == true else { return false }
        defaults?.removeObject(forKey: relaunchKey)
        return true
    }

    private var controller: SPUStandardUpdaterController!

    override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
    }

    let isActive = true

    var automaticallyChecksForUpdates: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    var receivesEarlyUpdates: Bool {
        get { UserDefaults.standard.bool(forKey: Self.earlyDefaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.earlyDefaultsKey) }
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    nonisolated func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        UpdaterPolicy.allowedChannels(receivesEarly: UserDefaults.standard.bool(forKey: Self.earlyDefaultsKey))
    }
}
