import AppKit
import XCTest
@testable import RSVPClipboard

private struct MockPasteboard: PasteboardProviding {
    var accessBehavior: NSPasteboard.AccessBehavior = .default
    var types: [NSPasteboard.PasteboardType]?
    var string: String?

    func string(forType dataType: NSPasteboard.PasteboardType) -> String? {
        dataType == .string ? string : nil
    }
}

final class ClipboardReaderTests: XCTestCase {
    private func read(_ pasteboard: MockPasteboard) -> ClipboardReadResult {
        ClipboardReader(pasteboard: pasteboard).read()
    }

    func testReadableTextIsReturnedUnmodified() {
        let source = "  吾輩は猫である。 https://example.com 名前はまだ無い。\n"
        XCTAssertEqual(
            read(MockPasteboard(types: [.string], string: source)),
            .text(source)
        )
    }

    func testAlwaysDenyWinsOverEverything() {
        XCTAssertEqual(
            read(MockPasteboard(accessBehavior: .alwaysDeny, types: [.string], string: "text")),
            .alwaysDenied
        )
        XCTAssertEqual(
            read(MockPasteboard(accessBehavior: .alwaysDeny, types: nil, string: nil)),
            .alwaysDenied
        )
    }

    func testDeniedWhenTextIsAdvertisedButCannotBeRead() {
        for behavior in [NSPasteboard.AccessBehavior.ask, .default] {
            XCTAssertEqual(
                read(MockPasteboard(accessBehavior: behavior, types: [.string], string: nil)),
                .denied,
                "behavior \(behavior.rawValue)"
            )
        }
    }

    func testEmptyTextCases() {
        // Nothing on the pasteboard.
        XCTAssertEqual(read(MockPasteboard(types: nil, string: nil)), .emptyText)
        XCTAssertEqual(read(MockPasteboard(types: [], string: nil)), .emptyText)
        // Only non-text data (an image, say).
        XCTAssertEqual(read(MockPasteboard(types: [.png], string: nil)), .emptyText)
        // Whitespace only.
        XCTAssertEqual(read(MockPasteboard(types: [.string], string: " \n\t  ")), .emptyText)
        XCTAssertEqual(read(MockPasteboard(types: [.string], string: "")), .emptyText)
    }

    func testUrlsOnly() {
        XCTAssertEqual(
            read(MockPasteboard(types: [.string], string: "https://example.com/a?b=1\nwww.example.org")),
            .urlsOnly
        )
    }

    func testFiveResultsAreDistinct() {
        let results: [ClipboardReadResult] = [
            read(MockPasteboard(types: [.string], string: "text")),
            read(MockPasteboard(accessBehavior: .alwaysDeny)),
            read(MockPasteboard(types: [.string], string: nil)),
            read(MockPasteboard(types: nil, string: nil)),
            read(MockPasteboard(types: [.string], string: "https://example.com")),
        ]
        XCTAssertEqual(results, [.text("text"), .alwaysDenied, .denied, .emptyText, .urlsOnly])
    }

    func testNoticeMappingAndSettingsButton() {
        XCTAssertNil(ClipboardNotice(.text("a")))
        XCTAssertEqual(ClipboardNotice(.denied), .denied)
        XCTAssertEqual(ClipboardNotice(.alwaysDenied), .alwaysDenied)
        XCTAssertEqual(ClipboardNotice(.emptyText), .emptyText)
        XCTAssertEqual(ClipboardNotice(.urlsOnly), .urlsOnly)
        XCTAssertTrue(ClipboardNotice.denied.offersSystemSettings)
        XCTAssertTrue(ClipboardNotice.alwaysDenied.offersSystemSettings)
        XCTAssertFalse(ClipboardNotice.emptyText.offersSystemSettings)
        XCTAssertFalse(ClipboardNotice.urlsOnly.offersSystemSettings)
    }

    func testPrivacySettingsOpensTheExpectedURL() {
        var opened: URL?
        _ = ClipboardPrivacySettings.open { url in
            opened = url
            return true
        }
        XCTAssertEqual(
            opened?.absoluteString,
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
        )
    }

    func testRealPasteboardConformsAndReportsABehavior() {
        // The system pasteboard type must satisfy the protocol; reading access
        // behavior never prompts.
        let pasteboard: any PasteboardProviding = NSPasteboard.general
        _ = pasteboard.accessBehavior
    }
}
