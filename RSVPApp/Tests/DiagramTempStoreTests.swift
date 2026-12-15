import Darwin
import Foundation
import XCTest
@testable import RSVPClipboard

final class DiagramTempStoreTests: XCTestCase {
    private var temporaryRoot: URL!

    override func setUpWithError() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("rsvp-store-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryRoot)
    }

    private func mode(of url: URL) throws -> mode_t {
        var metadata = stat()
        XCTAssertEqual(lstat(url.path, &metadata), 0)
        return metadata.st_mode & 0o777
    }

    func testDirectoriesArePrivateAndFilesAreOwnerOnly() throws {
        let store = try DiagramTempStore(temporaryDirectory: temporaryRoot)
        let url = try store.save("<!doctype html><html></html>")
        XCTAssertEqual(try mode(of: store.rootURL), 0o700)
        XCTAssertEqual(try mode(of: store.sessionURL), 0o700)
        XCTAssertEqual(try mode(of: url), 0o600)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "<!doctype html><html></html>")
    }

    func testCleanupRemovesTheSessionAndEmptyRootAndIsIdempotent() throws {
        let store = try DiagramTempStore(temporaryDirectory: temporaryRoot)
        _ = try store.save("x")
        store.cleanup()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.sessionURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.rootURL.path))
        store.cleanup()
        XCTAssertThrowsError(try store.save("y"))
    }

    func testStaleSessionsAreRemovedButLiveOnesSurvive() throws {
        let live = try DiagramTempStore(temporaryDirectory: temporaryRoot)
        let stale = live.rootURL.appendingPathComponent("session-stale", isDirectory: true)
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)

        let second = try DiagramTempStore(temporaryDirectory: temporaryRoot)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path), "a session without a lock is stale")
        XCTAssertTrue(FileManager.default.fileExists(atPath: live.sessionURL.path), "a locked session is alive")
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.sessionURL.path))
    }

    func testOversizedHTMLIsRejected() throws {
        let store = try DiagramTempStore(temporaryDirectory: temporaryRoot)
        let tooLarge = String(repeating: "a", count: DiagramTempStore.maximumByteCount + 1)
        XCTAssertThrowsError(try store.save(tooLarge))
    }
}
