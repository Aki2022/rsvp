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
        XCTAssertTrue(UpdaterPolicy.startsSparkle(environment: [:], overrideRoot: nil))
        XCTAssertFalse(UpdaterPolicy.startsSparkle(environment: ["XCTestConfigurationFilePath": "/tmp/x"], overrideRoot: nil))
        XCTAssertFalse(
            UpdaterPolicy.startsSparkle(environment: [:], overrideRoot: URL(fileURLWithPath: "/tmp/rsvp-smoke")),
            "test builds with their own data folder must not touch the owner's update settings or the network"
        )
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
