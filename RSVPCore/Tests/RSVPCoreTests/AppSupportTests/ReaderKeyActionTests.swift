import Testing
@testable import RSVPCore

@Suite("ReaderKeyAction key mapping")
struct ReaderKeyActionTests {
    @Test(arguments: [
        (UInt16(53), ReaderKeyAction.escape),
        (49, .pause),
        (1, .summary),
        (3, .diagram),
        (12, .quiz),
        (2, .diagnostics),
        (9, .speech),
        (44, .help),
        (0, .quizAnswer(.a)),
        (11, .quizAnswer(.b)),
        (8, .quizAnswer(.c)),
        (126, .speedChange(25)),
        (40, .speedChange(25)),
        (125, .speedChange(-25)),
        (38, .speedChange(-25)),
        (123, .seek(-10)),
        (4, .seek(-10)),
        (124, .seek(10)),
        (37, .seek(10)),
    ])
    func mapsKeyCodeToAction(keyCode: UInt16, expected: ReaderKeyAction) {
        #expect(ReaderKeyAction.action(for: keyCode) == expected)
    }

    @Test(arguments: [UInt16(6), 13, 36, 200, UInt16.max])
    func unmappedKeyCodeReturnsNil(keyCode: UInt16) {
        #expect(ReaderKeyAction.action(for: keyCode) == nil)
    }
}
