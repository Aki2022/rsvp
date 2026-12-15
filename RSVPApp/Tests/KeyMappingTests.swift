import RSVPCore
import XCTest
@testable import RSVPClipboard

final class KeyMappingTests: XCTestCase {
    func testEscapePauseAndFeatureKeys() {
        XCTAssertEqual(ReaderKeyAction.action(for: 53), .escape)
        XCTAssertEqual(ReaderKeyAction.action(for: 49), .pause)
        XCTAssertEqual(ReaderKeyAction.action(for: 1), .summary)
        XCTAssertEqual(ReaderKeyAction.action(for: 3), .diagram)
        XCTAssertEqual(ReaderKeyAction.action(for: 12), .quiz)
        XCTAssertEqual(ReaderKeyAction.action(for: 2), .diagnostics)
    }

    func testQuizAnswerKeys() {
        XCTAssertEqual(ReaderKeyAction.action(for: 0), .quizAnswer(.a))
        XCTAssertEqual(ReaderKeyAction.action(for: 11), .quizAnswer(.b))
        XCTAssertEqual(ReaderKeyAction.action(for: 8), .quizAnswer(.c))
    }

    func testSpeedKeysAreArrowsAndHK() {
        for keyCode: UInt16 in [126, 40] {
            XCTAssertEqual(ReaderKeyAction.action(for: keyCode), .speedChange(25), "keyCode \(keyCode)")
        }
        for keyCode: UInt16 in [125, 38] {
            XCTAssertEqual(ReaderKeyAction.action(for: keyCode), .speedChange(-25), "keyCode \(keyCode)")
        }
    }

    func testSeekKeysAreArrowsAndJL() {
        for keyCode: UInt16 in [123, 4] {
            XCTAssertEqual(ReaderKeyAction.action(for: keyCode), .seek(-10), "keyCode \(keyCode)")
        }
        for keyCode: UInt16 in [124, 37] {
            XCTAssertEqual(ReaderKeyAction.action(for: keyCode), .seek(10), "keyCode \(keyCode)")
        }
    }

    func testUnknownKeyCodesAreNotMapped() {
        // Return, Tab, Delete, W, 0xFFFF
        for keyCode: UInt16 in [36, 48, 51, 13, 0xFFFF] {
            XCTAssertNil(ReaderKeyAction.action(for: keyCode), "keyCode \(keyCode)")
        }
    }

    func testEveryMappedKeyCodeIsExactlyTheLegacySet() {
        let mapped = (UInt16(0)...200).filter { ReaderKeyAction.action(for: $0) != nil }
        XCTAssertEqual(Set(mapped), [53, 49, 1, 3, 12, 2, 0, 11, 8, 126, 40, 125, 38, 123, 4, 124, 37])
    }
}
