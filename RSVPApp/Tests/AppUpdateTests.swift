import Foundation
import RSVPCore
import XCTest
@testable import RSVPClipboard

@MainActor
final class RecordingUpdater: AppUpdating {
    var isActive = true
    var automaticallyChecksForUpdates = true
    var receivesEarlyUpdates = false
    private(set) var checks = 0
    func checkForUpdates() { checks += 1 }
}

@MainActor
final class AppUpdateTests: XCTestCase {
    func testInfoPlistPointsAtTheLatestReleaseFeedWithAPublicKey() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        XCTAssertEqual(info["SUFeedURL"] as? String, UpdateFeed.url.absoluteString)
        XCTAssertEqual(UpdateFeed.url.absoluteString, "https://github.com/Aki2022/rsvp/releases/latest/download/appcast.xml")
        let publicKey = try XCTUnwrap(info["SUPublicEDKey"] as? String)
        XCTAssertEqual(Data(base64Encoded: publicKey)?.count, 32, "an Ed25519 public key is 32 bytes")
        XCTAssertEqual(info["SUScheduledCheckInterval"] as? Int, 86_400, "check once a day")
        XCTAssertNotEqual(info["SUEnableSystemProfiling"] as? Bool, true, "send nothing beyond the version")
    }

    func testSparkleStartsOnlyInTheRealApp() {
        let owner = "com.rsvpclipboard.app"
        let smokeRoot = URL(fileURLWithPath: "/tmp/rsvp-smoke")
        XCTAssertTrue(UpdaterPolicy.startsSparkle(environment: [:], overrideRoot: nil, bundleIdentifier: owner))
        XCTAssertFalse(UpdaterPolicy.startsSparkle(environment: ["XCTestConfigurationFilePath": "/tmp/x"], overrideRoot: nil, bundleIdentifier: owner))
        XCTAssertFalse(
            UpdaterPolicy.startsSparkle(environment: [:], overrideRoot: smokeRoot, bundleIdentifier: owner),
            "test builds with their own data folder must not touch the owner's update settings or the network"
        )
        XCTAssertTrue(
            UpdaterPolicy.startsSparkle(environment: [:], overrideRoot: smokeRoot, bundleIdentifier: "com.rsvpclipboard.app.updatetest"),
            "the update test uses its own bundle ID, so its Sparkle settings are its own"
        )
        XCTAssertEqual(UpdaterPolicy.ownerBundleIdentifier, owner)
    }

    func testVersionAndFeedComeFromBuildSettings() throws {
        let plistURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Resources/Info.plist")
        let source = try XCTUnwrap(NSDictionary(contentsOf: plistURL) as? [String: Any])
        XCTAssertEqual(source["CFBundleShortVersionString"] as? String, "$(MARKETING_VERSION)")
        XCTAssertEqual(source["CFBundleVersion"] as? String, "$(CURRENT_PROJECT_VERSION)")
        XCTAssertEqual(source["SUFeedURL"] as? String, "$(RSVP_UPDATE_FEED_URL)")
    }

    func testEarlyChannelOnlyWhenOptedIn() {
        XCTAssertEqual(UpdaterPolicy.allowedChannels(receivesEarly: false), [])
        XCTAssertEqual(UpdaterPolicy.allowedChannels(receivesEarly: true), ["early"])
    }

    func testMenuCheckAsksTheUpdater() {
        let updater = RecordingUpdater()
        let state = makeState(updater: updater)

        state.checkForUpdates()

        XCTAssertEqual(updater.checks, 1)
    }

    func testInactiveUpdaterNeverChecksButKeepsTheToggles() {
        let updater = InactiveUpdater()
        XCTAssertFalse(updater.isActive)
        updater.automaticallyChecksForUpdates = false
        updater.receivesEarlyUpdates = true
        updater.checkForUpdates()
        XCTAssertFalse(updater.automaticallyChecksForUpdates)
        XCTAssertTrue(updater.receivesEarlyUpdates)
    }

    func testAppStateDefaultsToTheInactiveUpdater() {
        XCTAssertFalse(makeState(updater: nil).updater.isActive)
    }

    private func makeState(updater: (any AppUpdating)?) -> AppState {
        let suiteName = "com.rsvpclipboard.tests.update.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rsvp-update-test-\(UUID().uuidString)", isDirectory: true)
        let settings = SettingsStore(defaults: defaults)
        let history = HistoryCoordinator(store: ReadingHistoryStore(fileURL: tempDir.appendingPathComponent("history.json")))
        let prompts = PromptStore(baseDirectory: tempDir)
        if let updater {
            return AppState(settingsStore: settings, historyCoordinator: history, promptStore: prompts, updater: updater)
        }
        return AppState(settingsStore: settings, historyCoordinator: history, promptStore: prompts)
    }
}
