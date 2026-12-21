import XCTest
@testable import RSVPClipboard

@MainActor final class LocalSpeechCheck: XCTestCase {
    func testJapaneseSpeechPositions() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RSVP_LIVE_SPEECH"] == "1",
                          "Opt in to audible local speech with RSVP_LIVE_SPEECH=1")
        let (model, _) = makeViewModel(chunks: ["今日は", "いい", "天気です。", "次の", "文です。"])
        model.speech = AppleReaderSpeech()
        defer { model.close() }
        model.start()
        var seen: Set<Int> = []
        for _ in 0..<600 {
            seen.insert(model.currentIndex)
            if model.playbackMode == .originalFinished { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(seen, Set(0...4))
        XCTAssertEqual(model.playbackMode, .originalFinished)
    }
}
