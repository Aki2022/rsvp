import AppKit
import Carbon
import RSVPCore
import XCTest
@testable import RSVPClipboard

@MainActor
final class ReaderViewModelTests: XCTestCase {
    private let accuracy = 0.0001

    // MARK: Playback

    func testPlaybackAdvancesOnTheTimingTimeline() {
        // One-character chunks at 300 WPM are 0.2 s each; the last has no interval.
        let (viewModel, clock) = makeViewModel(chunks: ["あ", "い", "う"])
        viewModel.start()
        XCTAssertEqual(viewModel.displayText, "あ")
        XCTAssertEqual(
            ReadingTiming.displayDuration(for: "あ", wordsPerMinute: 300), 0.2, accuracy: accuracy
        )

        clock.advance(by: 0.19)
        XCTAssertEqual(viewModel.currentIndex, 0)
        clock.advance(by: 0.02)
        XCTAssertEqual(viewModel.currentIndex, 1)
        XCTAssertEqual(viewModel.displayText, "い")
        clock.advance(by: 0.2)
        XCTAssertEqual(viewModel.currentIndex, 2)
        XCTAssertEqual(viewModel.playbackMode, .originalFinished)
        XCTAssertEqual(viewModel.progressText, "00:00 / 00:00")
        XCTAssertEqual(clock.pendingTimerCount, 0)
    }

    func testSentenceEndingChunksStayLonger() {
        let (viewModel, clock) = makeViewModel(chunks: ["あ。", "い"])
        viewModel.start()
        let expected = ReadingTiming.displayDuration(for: "あ。", wordsPerMinute: 300)
        XCTAssertGreaterThan(expected, 0.2 * 1.9)
        clock.advance(by: expected - 0.01)
        XCTAssertEqual(viewModel.currentIndex, 0)
        clock.advance(by: 0.02)
        XCTAssertEqual(viewModel.currentIndex, 1)
    }

    func testPauseKeepsTheRemainingTimeOfTheCurrentChunk() {
        let (viewModel, clock) = makeViewModel(chunks: ["あ", "い", "う"])
        viewModel.start()

        clock.advance(by: 0.15)
        viewModel.handleKeyCode(49, isARepeat: false) // Space
        XCTAssertTrue(viewModel.isPaused)
        XCTAssertTrue(viewModel.showsPausedIndicator)
        XCTAssertEqual(clock.pendingTimerCount, 0)

        clock.advance(by: 30) // a long pause changes nothing
        XCTAssertEqual(viewModel.currentIndex, 0)
        XCTAssertEqual(viewModel.currentPosition, 0.15, accuracy: accuracy)

        viewModel.handleKeyCode(49, isARepeat: false) // resume: 0.05 s left
        XCTAssertFalse(viewModel.isPaused)
        clock.advance(by: 0.04)
        XCTAssertEqual(viewModel.currentIndex, 0)
        clock.advance(by: 0.02)
        XCTAssertEqual(viewModel.currentIndex, 1)
    }

    func testActiveReadingSecondsExcludePauses() {
        let (viewModel, clock) = makeViewModel(chunks: ["あ", "い", "う"])
        viewModel.start()
        clock.advance(by: 0.1)
        viewModel.togglePause()
        clock.advance(by: 100)
        viewModel.togglePause()
        clock.advance(by: 1)
        XCTAssertEqual(viewModel.playbackMode, .originalFinished)
        XCTAssertEqual(viewModel.activeReadingSeconds, 0.4, accuracy: accuracy)
    }

    func testSessionCompletionIsReportedOnceWithHistoryInputs() {
        let (viewModel, clock) = makeViewModel(chunks: ["あ", "い", "う"], isOnboardingSample: true, source: "あい う")
        var results: [ReaderSessionResult] = []
        viewModel.onSessionCompleted = { results.append($0) }
        viewModel.start()
        clock.advance(by: 5)

        XCTAssertEqual(results.count, 1)
        let result = results[0]
        XCTAssertTrue(result.isOnboardingSample)
        XCTAssertEqual(result.session.wordsPerMinute, 300)
        XCTAssertEqual(result.session.characterCount, 4)
        XCTAssertEqual(result.session.readingSeconds, 0.4, accuracy: accuracy)
        XCTAssertEqual(result.session.skippedCharacterCount, 0)

        // Seeking back and finishing again does not report a second session.
        viewModel.seek(by: -10)
        clock.advance(by: 5)
        XCTAssertEqual(viewModel.playbackMode, .originalFinished)
        XCTAssertEqual(results.count, 1)
    }

    // MARK: Speed

    func testSpeedKeysChangeByTwentyFiveAndClamp() {
        let (viewModel, _) = makeViewModel(chunks: ["あ", "い"], wordsPerMinute: 300)
        viewModel.handleKeyCode(126, isARepeat: false) // up
        XCTAssertEqual(viewModel.wordsPerMinute, 325)
        viewModel.handleKeyCode(40, isARepeat: true) // k, held down
        XCTAssertEqual(viewModel.wordsPerMinute, 350)
        viewModel.handleKeyCode(125, isARepeat: false) // down
        viewModel.handleKeyCode(38, isARepeat: false) // j
        XCTAssertEqual(viewModel.wordsPerMinute, 300)
        XCTAssertEqual(viewModel.speedText.contains("300"), true)
    }

    func testSpeedClampsToTheSupportedRange() {
        let (fast, _) = makeViewModel(chunks: ["あ", "い"], wordsPerMinute: 1190)
        fast.changeSpeed(by: 25)
        XCTAssertEqual(fast.wordsPerMinute, 1200)
        fast.changeSpeed(by: 25)
        XCTAssertEqual(fast.wordsPerMinute, 1200)

        let (slow, _) = makeViewModel(chunks: ["あ", "い"], wordsPerMinute: 40)
        slow.changeSpeed(by: -25)
        XCTAssertEqual(slow.wordsPerMinute, 30)
        slow.changeSpeed(by: -25)
        XCTAssertEqual(slow.wordsPerMinute, 30)

        let (outOfRange, _) = makeViewModel(chunks: ["あ", "い"], wordsPerMinute: 5000)
        XCTAssertEqual(outOfRange.wordsPerMinute, 1200)
    }

    func testSpeedChangeKeepsTheProgressFractionOfTheCurrentChunk() {
        let (viewModel, clock) = makeViewModel(chunks: ["あ", "い", "う"])
        viewModel.start()
        clock.advance(by: 0.1) // halfway through the first 0.2 s chunk

        viewModel.changeSpeed(by: 25) // 325 WPM: chunk is 60/325 s, still halfway
        let newInterval = 60.0 / 325.0
        XCTAssertEqual(viewModel.currentPosition, newInterval / 2, accuracy: accuracy)

        clock.advance(by: newInterval / 2 - 0.005)
        XCTAssertEqual(viewModel.currentIndex, 0)
        clock.advance(by: 0.01)
        XCTAssertEqual(viewModel.currentIndex, 1)
    }

    // MARK: Seek

    func testSeekForwardAndBackByTenSeconds() {
        let chunks = Array(repeating: "あ", count: 100) // 0.2 s each, 19.8 s in total
        let (viewModel, _) = makeViewModel(chunks: chunks)
        viewModel.start()
        XCTAssertEqual(viewModel.totalDuration, 19.8, accuracy: accuracy)

        viewModel.handleKeyCode(124, isARepeat: false) // right: +10 s
        XCTAssertEqual(viewModel.currentPosition, 10, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(viewModel.currentIndex, 49)
        XCTAssertLessThanOrEqual(viewModel.currentIndex, 50)

        viewModel.handleKeyCode(4, isARepeat: true) // h: -10 s
        XCTAssertEqual(viewModel.currentPosition, 0, accuracy: 0.01)
        XCTAssertEqual(viewModel.currentIndex, 0)

        // Seeking before the start clamps at 0.
        viewModel.seek(by: -10)
        XCTAssertEqual(viewModel.currentPosition, 0, accuracy: accuracy)
        XCTAssertEqual(viewModel.playbackMode, .original)
    }

    func testSeekPastTheEndFinishesAndCountsSkippedCharacters() {
        let chunks = (0..<100).map { _ in "あい" } // 2 characters each
        let (viewModel, _) = makeViewModel(chunks: chunks)
        var results: [ReaderSessionResult] = []
        viewModel.onSessionCompleted = { results.append($0) }
        viewModel.start()

        viewModel.seek(by: 1000)
        XCTAssertEqual(viewModel.playbackMode, .originalFinished)
        XCTAssertEqual(viewModel.currentIndex, 99)
        // Chunks 1...98 were never shown (chunk 0 was, and so is the last one).
        XCTAssertEqual(viewModel.skippedCharacterCount, 98 * 2)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.session.skippedCharacterCount, 196)
    }

    func testSeekingBackAndForwardDoesNotCountShownChunksAsSkipped() {
        let (viewModel, _) = makeViewModel(chunks: Array(repeating: "あ", count: 100))
        viewModel.start()
        viewModel.seek(by: 10)
        let skippedAfterFirstSeek = viewModel.skippedCharacterCount
        XCTAssertGreaterThan(skippedAfterFirstSeek, 0)

        viewModel.seek(by: -10)
        viewModel.seek(by: 10) // lands where it already was: nothing new is skipped
        XCTAssertEqual(viewModel.skippedCharacterCount, skippedAfterFirstSeek)
    }

    func testSeekWhilePausedStaysPaused() {
        let (viewModel, clock) = makeViewModel(chunks: Array(repeating: "あ", count: 100))
        viewModel.start()
        viewModel.togglePause()
        viewModel.seek(by: 10)
        XCTAssertTrue(viewModel.isPaused)
        XCTAssertEqual(clock.pendingTimerCount, 0)
        XCTAssertEqual(viewModel.currentPosition, 10, accuracy: 0.01)
    }

    // MARK: Keys

    func testUnknownKeysAreNotConsumedAndRepeatIsIgnoredForActionKeys() {
        let (viewModel, _) = makeViewModel(chunks: ["あ", "い"])
        viewModel.start()
        XCTAssertFalse(viewModel.handleKeyCode(13, isARepeat: false))
        XCTAssertTrue(viewModel.handleKeyCode(49, isARepeat: true)) // consumed, but ignored
        XCTAssertFalse(viewModel.isPaused)
    }

    func testEscapeAsksTheWindowToCloseOrClosesDirectly() {
        let (withWindow, _) = makeViewModel(chunks: ["あ", "い"])
        var closeRequests = 0
        withWindow.onCloseRequested = { closeRequests += 1 }
        withWindow.handleKeyCode(53, isARepeat: false)
        XCTAssertEqual(closeRequests, 1)

        let (standalone, _) = makeViewModel(chunks: ["あ", "い"])
        standalone.handleKeyCode(53, isARepeat: false)
        XCTAssertEqual(standalone.playbackMode, .closed)
    }

    func testCloseCancelsTimersAndIsIdempotent() {
        let (viewModel, clock) = makeViewModel(chunks: ["あ", "い", "う"])
        viewModel.start()
        viewModel.close()
        viewModel.close()
        XCTAssertEqual(viewModel.playbackMode, .closed)
        XCTAssertEqual(clock.pendingTimerCount, 0)
        clock.advance(by: 5)
        XCTAssertEqual(viewModel.currentIndex, 0)
    }

    // MARK: AI actions without a provider

    func testSummaryWithoutProviderFailsGracefullyAndCanReturnToReading() {
        let (viewModel, clock) = makeViewModel(chunks: ["あ", "い", "う"])
        viewModel.start()
        viewModel.handleKeyCode(1, isARepeat: false) // s
        XCTAssertEqual(viewModel.playbackMode, .summaryFailed)
        XCTAssertEqual(viewModel.statusText, ReaderAIError.unavailable.detail)
        XCTAssertEqual(clock.pendingTimerCount, 0)

        viewModel.handleKeyCode(49, isARepeat: false) // Space: back to the original text
        XCTAssertEqual(viewModel.playbackMode, .original)
        XCTAssertEqual(viewModel.displayText, "あ")
        clock.advance(by: 5)
        XCTAssertEqual(viewModel.playbackMode, .originalFinished)
    }

    func testQuizWithoutProviderShowsAnErrorAndSpaceReturns() {
        let (viewModel, _) = makeViewModel(chunks: ["あ", "い", "う"])
        viewModel.start()
        viewModel.handleKeyCode(12, isARepeat: false) // q
        XCTAssertEqual(viewModel.playbackMode, .quizError)
        XCTAssertTrue(viewModel.statusText.contains(ReaderAIError.unavailable.detail))

        // No diagnostic text exists, so d does nothing.
        viewModel.handleKeyCode(2, isARepeat: false)
        XCTAssertNil(viewModel.quizContent)

        viewModel.handleKeyCode(49, isARepeat: false)
        XCTAssertEqual(viewModel.playbackMode, .original)
        XCTAssertFalse(viewModel.isPaused)
    }

    func testDiagramWithoutProviderReturnsPausedWithAStatus() {
        let (viewModel, _) = makeViewModel(chunks: ["あ", "い", "う"])
        viewModel.start()
        viewModel.handleKeyCode(3, isARepeat: false) // f
        XCTAssertEqual(viewModel.playbackMode, .original)
        XCTAssertTrue(viewModel.isPaused)
        XCTAssertTrue(viewModel.statusText.contains(ReaderAIError.unavailable.detail))
        viewModel.close()
    }

    // MARK: AI actions with a provider

    func testSummaryReplacesTheTextAndPlaysIt() async throws {
        let clock = ManualClock()
        let viewModel = try XCTUnwrap(ReaderViewModel(
            sourceText: "本文です",
            chunker: ClosureChunker { $0.contains("要約") ? ["要", "約"] : ["あ", "い", "う"] },
            clock: clock
        ))
        let received = LockedBox("")
        viewModel.aiHooks.summary = { source in
            received.value = source
            return "**要約** です"
        }
        viewModel.start()
        viewModel.summarize()
        XCTAssertEqual(viewModel.playbackMode, .generatingSummary)
        XCTAssertEqual(clock.pendingTimerCount, 0)

        let finished = await waitUntil { viewModel.playbackMode == .summary }
        XCTAssertTrue(finished)
        XCTAssertEqual(received.value, "本文です", "the summary is requested for the original text")
        XCTAssertEqual(viewModel.tokens, ["要", "約"], "markdown is stripped before chunking")
        XCTAssertEqual(viewModel.displayText, "要")
        XCTAssertEqual(viewModel.currentIndex, 0)
        clock.advance(by: 5)
        XCTAssertEqual(viewModel.playbackMode, .summaryFinished)
        // A summary is never recorded as the reading session.
        XCTAssertEqual(viewModel.activeReadingSeconds, 0, accuracy: accuracy)

        // The summary can only be requested once.
        viewModel.summarize()
        XCTAssertEqual(viewModel.playbackMode, .summaryFinished)
    }

    func testQuizFlowAnswersAdvancesAndReportsTheAttempt() async {
        let (viewModel, _) = makeViewModel(chunks: ["あ", "い", "う"])
        let requestedTarget = LockedBox(0)
        viewModel.aiHooks.quiz = { _, target in
            requestedTarget.value = target
            return sampleQuiz
        }
        var attempts: [QuizAttempt] = []
        viewModel.onQuizCompleted = { attempts.append($0) }
        viewModel.start()

        viewModel.handleKeyCode(12, isARepeat: false) // q
        XCTAssertEqual(viewModel.playbackMode, .generatingQuiz)
        let ready = await waitUntil { viewModel.playbackMode == .quiz }
        XCTAssertTrue(ready)
        XCTAssertEqual(requestedTarget.value, 3, "short text asks for the minimum of three questions")
        XCTAssertEqual(viewModel.progressText, String(format: String(localized: "reader.quiz.progress"), 1, 3))

        // Answers: correct, wrong, correct.
        viewModel.handleKeyCode(0, isARepeat: false) // a (correct)
        guard case let .feedback(_, _, isCorrect, score)? = viewModel.quizContent else {
            return XCTFail("expected feedback")
        }
        XCTAssertTrue(isCorrect)
        XCTAssertNil(score)
        viewModel.handleKeyCode(49, isARepeat: false) // next
        viewModel.handleKeyCode(8, isARepeat: false) // c (wrong, answer is b)
        viewModel.handleKeyCode(0, isARepeat: false) // already answered: ignored
        viewModel.handleKeyCode(49, isARepeat: false)
        viewModel.handleKeyCode(8, isARepeat: false) // c (correct)
        guard case let .feedback(_, _, _, finalScore)? = viewModel.quizContent else {
            return XCTFail("expected final feedback")
        }
        XCTAssertEqual(finalScore, ReaderQuizContent.FinalScore(correct: 2, total: 3))

        viewModel.handleKeyCode(49, isARepeat: false) // back to reading
        XCTAssertEqual(attempts, [QuizAttempt(correctCount: 2, questionCount: 3)])
        XCTAssertNil(viewModel.quizContent)
        XCTAssertEqual(viewModel.playbackMode, .original)
        XCTAssertTrue(viewModel.isPaused, "reading stays paused after a quiz")
        XCTAssertTrue(viewModel.focusHighlightEnabled)
    }

    func testQuizWithTooFewQuestionsIsRejected() async {
        let (viewModel, _) = makeViewModel(chunks: ["あ", "い", "う"])
        viewModel.aiHooks.quiz = { _, _ in Quiz(questions: Array(sampleQuiz.questions.prefix(2))) }
        viewModel.start()
        viewModel.startQuiz()
        let failed = await waitUntil { viewModel.playbackMode == .quizError }
        XCTAssertTrue(failed)
        XCTAssertTrue(viewModel.statusText.contains(String(localized: "reader.error.quizInsufficient")))
    }

    func testQuizDiagnosticToggleWithD() async {
        let (viewModel, _) = makeViewModel(chunks: ["あ", "い", "う"])
        viewModel.aiHooks.quiz = { _, _ in
            throw ReaderAIError(detail: "失敗しました", diagnostic: "stderr [REDACTED]")
        }
        viewModel.start()
        viewModel.startQuiz()
        let failed = await waitUntil { viewModel.playbackMode == .quizError }
        XCTAssertTrue(failed)
        XCTAssertNil(viewModel.quizContent)
        XCTAssertTrue(viewModel.statusText.contains(String(localized: "reader.quiz.diagnosticHint")))

        viewModel.handleKeyCode(2, isARepeat: false) // d
        XCTAssertEqual(viewModel.quizContent, .diagnostic("stderr [REDACTED]"))
        viewModel.handleKeyCode(2, isARepeat: false) // d again: back
        XCTAssertNil(viewModel.quizContent)
        viewModel.handleKeyCode(2, isARepeat: true) // held: ignored
        XCTAssertNil(viewModel.quizContent)
    }

    func testClosingWhileGeneratingIgnoresTheLateResult() async {
        let (viewModel, _) = makeViewModel(chunks: ["あ", "い", "う"])
        viewModel.aiHooks.quiz = { _, _ in
            try await Task.sleep(nanoseconds: 100_000_000)
            return sampleQuiz
        }
        viewModel.start()
        viewModel.startQuiz()
        viewModel.close()
        try? await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(viewModel.playbackMode, .closed)
        XCTAssertNil(viewModel.quizContent)
    }

    func testDiagramIsSavedPrivatelyOpenedAndRemovedOnClose() async throws {
        let (viewModel, _) = makeViewModel(chunks: ["あ", "い", "う"])
        viewModel.aiHooks.diagram = { _ in "<!doctype html><html><head></head><body>ok</body></html>" }
        var openedURL: URL?
        viewModel.openURL = { url in
            openedURL = url
            return true
        }
        viewModel.start()
        viewModel.createDiagram()
        let done = await waitUntil { openedURL != nil }
        XCTAssertTrue(done)
        let url = try XCTUnwrap(openedURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(viewModel.playbackMode, .original)
        XCTAssertTrue(viewModel.isPaused)

        viewModel.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
    }

    // MARK: Layout helpers

    func testFocusIndexMatchesLegacyFormula() {
        XCTAssertNil(ReaderLayout.focusIndex(forCount: 0))
        XCTAssertEqual(ReaderLayout.focusIndex(forCount: 1), 0)
        XCTAssertEqual(ReaderLayout.focusIndex(forCount: 2), 0)
        XCTAssertEqual(ReaderLayout.focusIndex(forCount: 4), 1)
        XCTAssertEqual(ReaderLayout.focusIndex(forCount: 10), 3)
        XCTAssertEqual(ReaderLayout.focusIndex(forCount: 32), 9)
    }

    func testWindowSizeIsCappedAndFitsSmallScreens() {
        XCTAssertEqual(ReaderLayout.windowSize(in: CGRect(x: 0, y: 0, width: 2000, height: 1200)), CGSize(width: 960, height: 460))
        XCTAssertEqual(ReaderLayout.windowSize(in: CGRect(x: 0, y: 0, width: 500, height: 400)), CGSize(width: 468, height: 352))
    }

    func testFontShrinksToFitButNeverBelowTheMinimum() {
        let roomy = ReaderLayout.fittingFontSize(for: "あ", available: CGSize(width: 800, height: 300), maximum: 128)
        XCTAssertEqual(roomy, 128)
        let long = String(repeating: "あ", count: 32)
        let tight = ReaderLayout.fittingFontSize(for: long, available: CGSize(width: 300, height: 100), maximum: 128)
        XCTAssertLessThan(tight, 128)
        XCTAssertGreaterThanOrEqual(tight, ReaderAppearance.minimumFontSize)
    }
}

// MARK: - Opening the Reader

private final class MockPasteboard: PasteboardProviding {
    var accessBehavior: NSPasteboard.AccessBehavior = .default
    var string: String?
    var markers: [NSPasteboard.PasteboardType] = []
    var types: [NSPasteboard.PasteboardType]? { string == nil ? nil : [.string] + markers }
    private(set) var readCount = 0

    func string(forType dataType: NSPasteboard.PasteboardType) -> String? {
        readCount += 1
        return string
    }
}

@MainActor
private final class MockPresenter: ReaderPresenting {
    var showCount = 0
    var bringToFrontCount = 0
    var closed = false
    var onClosed: (() -> Void)?
    func show() { showCount += 1 }
    func bringToFront() { bringToFrontCount += 1 }
    func close() {
        closed = true
        onClosed?()
    }
}

@MainActor
private final class MockNoticePresenter: ClipboardNoticePresenting {
    var notices: [ClipboardNotice] = []
    func show(_ notice: ClipboardNotice) { notices.append(notice) }
}

@MainActor
final class OpenReaderTests: XCTestCase {
    private struct Harness {
        let state: AppState
        let pasteboard: MockPasteboard
        let notices: MockNoticePresenter
        let presenters: () -> [MockPresenter]
    }

    private func makeHarness() -> Harness {
        let suiteName = "com.rsvpclipboard.tests.openreader.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rsvp-openreader-test-\(UUID().uuidString)", isDirectory: true)
        let settingsStore = SettingsStore(defaults: defaults)
        let historyStore = ReadingHistoryStore(fileURL: tempDir.appendingPathComponent("history.json"))
        let historyCoordinator = HistoryCoordinator(store: historyStore)
        let promptStore = PromptStore(baseDirectory: tempDir)
        let pasteboard = MockPasteboard()
        let notices = MockNoticePresenter()
        var created: [MockPresenter] = []
        let state = AppState(
            hotkeyManager: GlobalHotkeyManager(
                keyCode: 111,
                carbonModifiers: UInt32(controlKey | optionKey | cmdKey | shiftKey),
                signature: 0x5453_5432,
                hotKeyIdentifier: 3
            ),
            clipboardReader: ClipboardReader(pasteboard: pasteboard),
            chunker: WhitespaceChunker(),
            settingsStore: settingsStore,
            historyCoordinator: historyCoordinator,
            promptStore: promptStore,
            presenterFactory: { _, onClosed in
                let presenter = MockPresenter()
                presenter.onClosed = onClosed
                created.append(presenter)
                return presenter
            },
            noticePresenter: notices
        )
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        return Harness(state: state, pasteboard: pasteboard, notices: notices, presenters: { created })
    }

    func testProtectedClipboardIsSkippedOnlyOnOpen() {
        let harness = makeHarness()
        harness.pasteboard.string = "one two three"
        harness.pasteboard.markers = [.init("org.nspasteboard.ConcealedType")]
        harness.state.readClipboard(onOpen: true)
        XCTAssertEqual(harness.pasteboard.readCount, 0)
        XCTAssertEqual(harness.notices.notices, [.protected])
        harness.state.readClipboard()
        XCTAssertTrue(harness.state.isReaderOpen)
    }

    func testReadingTheClipboardOpensOneReader() throws {
        let harness = makeHarness()
        harness.pasteboard.string = "one two three"
        harness.state.readClipboard()

        let viewModel = try XCTUnwrap(harness.state.readerViewModel)
        XCTAssertEqual(viewModel.tokens, ["one", "two", "three"])
        XCTAssertEqual(harness.presenters().count, 1)
        XCTAssertEqual(harness.presenters()[0].showCount, 1)
        XCTAssertTrue(harness.state.isReaderOpen)
    }

    func testOpeningAgainKeepsTheExistingSessionAndDoesNotReadTheClipboard() throws {
        let harness = makeHarness()
        harness.pasteboard.string = "first text here"
        harness.state.readClipboard()
        let first = try XCTUnwrap(harness.state.readerViewModel)
        first.start() // the mock presenter does not start playback
        first.togglePause()
        let readsBefore = harness.pasteboard.readCount

        harness.pasteboard.string = "completely different clipboard"
        harness.state.readClipboard() // hotkey or menu while the Reader is open
        harness.state.readClipboard()

        XCTAssertTrue(harness.state.readerViewModel === first)
        XCTAssertEqual(first.tokens, ["first", "text", "here"])
        XCTAssertEqual(first.originalText, "first text here")
        XCTAssertTrue(first.isPaused, "the session is untouched")
        XCTAssertEqual(harness.presenters().count, 1, "no second window")
        XCTAssertEqual(harness.presenters()[0].showCount, 1)
        XCTAssertEqual(harness.presenters()[0].bringToFrontCount, 2)
        XCTAssertEqual(harness.pasteboard.readCount, readsBefore, "no clipboard access prompt for a no-op")
    }

    func testClosingReleasesTheSessionAndTheNextReadStartsFresh() throws {
        let harness = makeHarness()
        harness.pasteboard.string = "alpha beta"
        harness.state.readClipboard()
        let first = try XCTUnwrap(harness.state.readerViewModel)

        harness.presenters()[0].close()
        XCTAssertNil(harness.state.readerViewModel)
        XCTAssertFalse(harness.state.isReaderOpen)

        harness.pasteboard.string = "gamma delta epsilon"
        harness.state.readClipboard()
        let second = try XCTUnwrap(harness.state.readerViewModel)
        XCTAssertFalse(second === first)
        XCTAssertEqual(second.tokens, ["gamma", "delta", "epsilon"])
        XCTAssertEqual(harness.presenters().count, 2)
    }

    func testEachFailureShowsItsOwnNoticeAndNoReader() {
        let harness = makeHarness()

        harness.pasteboard.accessBehavior = .alwaysDeny
        harness.state.readClipboard()
        harness.pasteboard.accessBehavior = .default
        harness.pasteboard.string = nil
        harness.state.readClipboard()
        harness.pasteboard.string = "https://example.com"
        harness.state.readClipboard()

        XCTAssertEqual(harness.notices.notices, [.alwaysDenied, .emptyText, .urlsOnly])
        XCTAssertNil(harness.state.readerViewModel)
        XCTAssertTrue(harness.presenters().isEmpty)
    }

    func testHotkeyPressOpensTheReaderLikeTheMenuItem() {
        let harness = makeHarness()
        harness.pasteboard.string = "via hotkey"
        XCTAssertTrue(harness.state.hotkeyManager.handleHotKey(
            EventHotKeyID(signature: 0x5453_5432, id: 3)
        ))
        XCTAssertTrue(harness.state.isReaderOpen)
    }

    func testRealBudouXChunkerLoadsFromTheAppBundle() throws {
        let chunker = try BudouXChunker()
        XCTAssertFalse(chunker.chunks(for: "今日はとても良い天気です。").isEmpty)
    }

    func testRealWindowControllerUsesTheLegacyWindowSetup() throws {
        let viewModel = try XCTUnwrap(ReaderViewModel(sourceText: "a b c", chunker: WhitespaceChunker()))
        var closedCount = 0
        let controller = ReaderWindowController(viewModel: viewModel) { closedCount += 1 }
        let window = controller.window
        XCTAssertTrue(window.styleMask.isSuperset(of: [.titled, .closable, .miniaturizable, .resizable]))
        XCTAssertFalse(window.hidesOnDeactivate)
        XCTAssertLessThanOrEqual(window.contentRect(forFrameRect: window.frame).width, 960)
        XCTAssertLessThanOrEqual(window.contentRect(forFrameRect: window.frame).height, 460)

        controller.close()
        XCTAssertEqual(viewModel.playbackMode, .closed)
        XCTAssertEqual(closedCount, 1)
        controller.close()
        XCTAssertEqual(closedCount, 1)
    }

    func testAppStateWiresSettingsHistoryAndHotkeyRecording() throws {
        let harness = makeHarness()
        harness.state.settingsStore.initialWPM = 450
        harness.state.settingsStore.theme = .light
        harness.state.settingsStore.fontSize = 96
        harness.state.settingsStore.appLanguage = .english
        harness.state.settingsStore.hotkeyKeyCode = 111
        harness.state.settingsStore.hotkeyModifiers = UInt32(controlKey | optionKey | cmdKey | shiftKey)

        harness.state.start()
        defer { harness.state.hotkeyManager.unregister() }
        XCTAssertEqual(harness.state.hotkeyManager.registrationStatus, .registered)
        XCTAssertNotNil(harness.state.promptMigrationResult)

        harness.state.setHotkeyRecordingActive(true)
        XCTAssertNil(harness.state.hotkeyManager.registrationStatus)
        harness.state.setHotkeyRecordingActive(false)
        XCTAssertEqual(harness.state.hotkeyManager.registrationStatus, .registered)

        harness.pasteboard.string = "one"
        harness.state.readClipboard()
        let viewModel = try XCTUnwrap(harness.state.readerViewModel)
        XCTAssertEqual(viewModel.wordsPerMinute, 450)
        XCTAssertEqual(viewModel.appearance.theme, .light)
        XCTAssertEqual(viewModel.appearance.maximumFontSize, 96)
        XCTAssertEqual(viewModel.locale, Locale(identifier: "en"))

        viewModel.start()
        XCTAssertEqual(harness.state.historyCoordinator.sessions.count, 1)
        harness.presenters()[0].close()

        // Onboarding sample must never enter history.
        harness.state.openReader(for: "sample", isOnboardingSample: true)
        let sampleVM = try XCTUnwrap(harness.state.readerViewModel)
        sampleVM.start()
        XCTAssertEqual(harness.state.historyCoordinator.sessions.count, 1)
    }
}

@MainActor
private final class SpeechProbe: ReaderSpeech {
    var events: [@MainActor @Sendable (SpeechEvent) -> Void] = []
    func speak(_ phrase: SpeechPhrase, wpm: Int, onEvent: @escaping @MainActor @Sendable (SpeechEvent) -> Void) {
        events.append(onEvent)
    }
    func stop() {}
}

extension ReaderViewModelTests {
    func testSpeechFollowsUTF16AndWaitsForFinish() {
        let (model, clock) = makeViewModel(chunks: ["😀朝", "です。", "次"])
        let speech = SpeechProbe()
        var completed: ReadingSession?
        model.onSessionCompleted = { completed = $0.session }
        model.speech = speech
        model.start()
        XCTAssertEqual(clock.pendingTimerCount, 0)
        guard let first = speech.events.first else { return XCTFail() }
        first(.position(3))
        XCTAssertEqual(model.displayText, "です。")
        first(.finished)
        XCTAssertEqual(model.displayText, "次")
        XCTAssertEqual(model.playbackMode, .original)
        model.togglePause()
        speech.events.last?(.finished)
        XCTAssertEqual(model.playbackMode, .original)
        model.togglePause()
        model.changeSpeed(by: 25)
        XCTAssertEqual(speech.events.count, 4)
        XCTAssertNil(completed)
        first(.finished)
        XCTAssertEqual(model.playbackMode, .original)
        speech.events.last?(.finished)
        XCTAssertEqual(completed?.speechEnabled, true)
        XCTAssertEqual(model.playbackMode, .originalFinished)
    }

    func testSpeechRateIncreasesAcrossTheReaderRange() {
        let rates = stride(from: ReadingTiming.minimumWordsPerMinute,
                           through: ReadingTiming.maximumWordsPerMinute,
                           by: ReadingTiming.speedStep).map { AppleReaderSpeech.rate(for: $0) }
        XCTAssertTrue(zip(rates, rates.dropFirst()).allSatisfy { $0 < $1 })
    }

    func testSpeechFailurePausesAndCanRetry() {
        let (model, _) = makeViewModel(chunks: ["one", "two"])
        let speech = SpeechProbe()
        model.speech = speech
        model.start()
        speech.events.first?(.failed)
        XCTAssertTrue(model.isPaused)
        XCTAssertFalse(model.statusText.isEmpty)
        model.togglePause()
        XCTAssertEqual(model.statusText, "")
        speech.events.last?(.position(4))
        XCTAssertEqual(model.displayText, "two")
    }

    func testSpeechSeekAndCloseDiscardPriorEvents() {
        let (model, _) = makeViewModel(chunks: Array(repeating: "word", count: 100))
        let speech = SpeechProbe()
        model.speech = speech
        model.start()
        model.seek(by: 10)
        let index = model.currentIndex
        XCTAssertGreaterThan(index, 0)
        speech.events.first?(.finished)
        XCTAssertEqual(model.currentIndex, index)
        model.close()
        speech.events.last?(.finished)
        XCTAssertEqual(model.playbackMode, .closed)
    }
}

extension OpenReaderTests {
    func testMetricsRequireConsentAtOpenAndCompletion() throws {
        let h = makeHarness()
        let metrics = h.state.settingsStore.metrics
        XCTAssertFalse(metrics.enabled)
        let old = try XCTUnwrap(h.state.openReader(for: "before"))
        metrics.setEnabled(true)
        old.start()
        XCTAssertEqual(metrics.total.readings, 0)
        h.presenters().last?.close()
        let sample = try XCTUnwrap(h.state.openReader(for: "practice", isOnboardingSample: true))
        sample.start()
        sample.onQuizCompleted?(QuizAttempt(correctCount: 1, questionCount: 1))
        XCTAssertEqual(metrics.total, .init())
        h.presenters().last?.close()
        let reader = try XCTUnwrap(h.state.openReader(for: "private"))
        reader.start()
        reader.onQuizCompleted?(QuizAttempt(correctCount: 1, questionCount: 2))
        XCTAssertEqual(metrics.total.readings, 1)
        XCTAssertEqual(metrics.total.questions, 2)
        metrics.setEnabled(false)
        metrics.setEnabled(true)
        reader.onQuizCompleted?(QuizAttempt(correctCount: 1, questionCount: 1))
        XCTAssertEqual(metrics.total, .init())
        try h.state.historyCoordinator.deleteAll()
        XCTAssertFalse(metrics.enabled)
    }

    func testLocalMetricsRetentionAndRevocation() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var date = Date()
        let metrics = LocalMetrics(defaults: defaults, now: { date })
        metrics.setEnabled(true)
        let id = try XCTUnwrap(metrics.consent)
        metrics.recordReading(speech: true, consent: id)
        let saved = try XCTUnwrap(defaults.data(forKey: LocalMetrics.key))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: [String: Int]])
        XCTAssertEqual(json.count, 1)
        XCTAssertEqual(Set(try XCTUnwrap(json.values.first).keys), ["readings","spoken","correct","questions"])
        date.addTimeInterval(89 * 86400)
        XCTAssertEqual(LocalMetrics(defaults: defaults, now: { date }).total.spoken, 1)
        date.addTimeInterval(86400)
        metrics.prune()
        XCTAssertEqual(metrics.total, .init())
        metrics.setEnabled(false)
        XCTAssertNil(defaults.data(forKey: LocalMetrics.key))
        XCTAssertFalse(LocalMetrics(defaults: defaults).enabled)
        metrics.setEnabled(true)
        XCTAssertNotEqual(id, metrics.consent)
    }
}

// MARK: - Voice key and shortcut help

extension ReaderViewModelTests {
    func testVoiceKeySwitchesSpeechWithoutLosingThePlace() {
        let (model, clock) = makeViewModel(chunks: ["one", "two", "three"])
        let speech = SpeechProbe()
        model.speechFactory = { speech }
        model.start()
        XCTAssertEqual(clock.pendingTimerCount, 1)

        XCTAssertTrue(model.handleKeyCode(9, isARepeat: false))
        XCTAssertEqual(speech.events.count, 1)
        XCTAssertEqual(clock.pendingTimerCount, 0)
        speech.events.last?(.position(4))
        XCTAssertEqual(model.displayText, "two")

        model.handleKeyCode(9, isARepeat: true)
        XCTAssertNotNil(model.speech, "holding the key must not flip it back")
        model.handleKeyCode(9, isARepeat: false)
        XCTAssertNil(model.speech)
        XCTAssertEqual(model.displayText, "two")
        XCTAssertEqual(clock.pendingTimerCount, 1)
    }

    func testVoiceKeyWhilePausedStaysPaused() {
        let (model, clock) = makeViewModel(chunks: ["one", "two", "three"])
        let speech = SpeechProbe()
        model.speechFactory = { speech }
        model.start()
        model.togglePause()
        model.handleKeyCode(9, isARepeat: false)
        XCTAssertTrue(model.isPaused)
        XCTAssertTrue(speech.events.isEmpty)
        XCTAssertEqual(clock.pendingTimerCount, 0)
        model.togglePause()
        XCTAssertEqual(speech.events.count, 1)
    }

    func testHelpPausesReadingAndResumesWhenClosed() {
        let (model, clock) = makeViewModel(chunks: ["one", "two", "three"])
        var closeRequests = 0
        model.onCloseRequested = { closeRequests += 1 }
        model.start()

        for closingKey: UInt16 in [44, 53, 49] {
            XCTAssertTrue(model.handleKeyCode(44, isARepeat: false))
            XCTAssertTrue(model.showsHelp)
            XCTAssertTrue(model.isPaused)
            XCTAssertEqual(clock.pendingTimerCount, 0)
            model.handleKeyCode(closingKey, isARepeat: false)
            XCTAssertFalse(model.showsHelp, "keyCode \(closingKey)")
            XCTAssertFalse(model.isPaused, "keyCode \(closingKey)")
            XCTAssertEqual(clock.pendingTimerCount, 1)
        }
        XCTAssertEqual(closeRequests, 0, "Esc closes the help first, not the Reader")
        model.handleKeyCode(53, isARepeat: false)
        XCTAssertEqual(closeRequests, 1)
    }

    func testHelpKeepsAPauseTheReaderAlreadyHad() {
        let (model, _) = makeViewModel(chunks: ["one", "two", "three"])
        model.start()
        model.togglePause()
        model.toggleHelp()
        model.toggleHelp()
        XCTAssertTrue(model.isPaused)
    }

    func testAnotherKeyClosesHelpAndStillActs() {
        let (model, _) = makeViewModel(chunks: ["one", "two", "three"])
        model.start()
        let speed = model.wordsPerMinute
        model.toggleHelp()
        model.handleKeyCode(126, isARepeat: false)
        XCTAssertFalse(model.showsHelp)
        XCTAssertFalse(model.isPaused)
        XCTAssertEqual(model.wordsPerMinute, speed + 25)
    }
}
