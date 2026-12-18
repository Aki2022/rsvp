import Foundation
import XCTest
@testable import RSVPClipboard

/// The UI smoke test launches a second copy of the app with `RSVP_DATA_ROOT` so it never
/// touches the owner's settings, history or prompts. Release builds must ignore it.
final class AppDataLocationTests: XCTestCase {
    func testWithoutOverrideUsesStandardLocations() {
        let location = AppDataLocation.resolve(environment: [:], honorsOverride: true)

        XCTAssertNil(location.overrideRoot)
        XCTAssertEqual(location.historyFileURL, ReadingHistoryStoreDefaults.fileURL)
        XCTAssertEqual(location.supportDirectory, ReadingHistoryStoreDefaults.supportDirectory)
    }

    func testOverridePutsEveryFileUnderTheRoot() {
        let root = "/private/tmp/rsvp-ui-smoke-test-root"
        let location = AppDataLocation.resolve(environment: ["RSVP_DATA_ROOT": root], honorsOverride: true)

        XCTAssertEqual(location.overrideRoot?.path, root)
        XCTAssertEqual(location.supportDirectory.path, root + "/Application Support")
        XCTAssertEqual(location.historyFileURL.path, root + "/Application Support/history.json")
        XCTAssertEqual(location.defaultsSuiteName, "com.rsvpclipboard.app.uitest")
    }

    func testOverrideIsIgnoredWhenNotHonored() {
        let location = AppDataLocation.resolve(
            environment: ["RSVP_DATA_ROOT": "/private/tmp/ignored"],
            honorsOverride: false
        )

        XCTAssertNil(location.overrideRoot)
        XCTAssertNil(location.defaultsSuiteName)
    }

    func testRelativeOrEmptyOverrideIsIgnored() {
        for value in ["", "relative/path"] {
            let location = AppDataLocation.resolve(environment: ["RSVP_DATA_ROOT": value], honorsOverride: true)
            XCTAssertNil(location.overrideRoot, "value: \(value)")
        }
    }

    func testOverrideDefaultsAreSeparateFromStandard() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let location = AppDataLocation.resolve(environment: ["RSVP_DATA_ROOT": root], honorsOverride: true)
        let defaults = try XCTUnwrap(location.makeDefaults())
        defer { defaults.removePersistentDomain(forName: try! XCTUnwrap(location.defaultsSuiteName)) }

        XCTAssertFalse(defaults === UserDefaults.standard)
    }
}

/// The standard locations, spelled out so the test does not reuse the code under test.
private enum ReadingHistoryStoreDefaults {
    static var supportDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/RSVP Clipboard", isDirectory: true)
    }

    static var fileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/RSVP Clipboard/history.json")
    }
}
