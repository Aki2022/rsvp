import AppKit
import Foundation
import RSVPCore
import XCTest
@testable import RSVPClipboard

/// Reading history: what gets saved, how quizzes attach, CSV, Delete All.
/// Readers are wired the way `AppState` wires them (`onSessionCompleted` / `onQuizCompleted`).
@MainActor
final class HistoryTests: XCTestCase {
    /// Per-test folder, removed in `tearDown`.
    private nonisolated let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("HistoryTests-\(UUID().uuidString)", isDirectory: true)
    private var store: ReadingHistoryStore {
        ReadingHistoryStore(fileURL: directory.appendingPathComponent("history.json"))
    }
    private let finishedAt = Date(timeIntervalSince1970: 1_800_000_000)
    private let accuracy = 0.0001

    /// Distinctive source text: it must never appear in the stored file or the CSV.
    private let sourceText = "秘密の原文"
    private let sourceChunks = ["秘", "密", "の", "原", "文"]

    // Key codes of the Reader: q = 12, a = 0, b = 11, c = 8, next = 49 (space).
    private let keyQuiz: UInt16 = 12
    private let keyA: UInt16 = 0
    private let keyB: UInt16 = 11
    private let keyC: UInt16 = 8
    private let keyNext: UInt16 = 49

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    // MARK: Acceptance 1: a finished original reading saves one session with exact stats and no text

    func testFinishingOriginalReadingSavesOneSessionWithExactStatsAndNoText() throws {
        let coordinator = HistoryCoordinator(store: store)
        let (viewModel, clock) = makeViewModel(chunks: sourceChunks, wordsPerMinute: 300, source: sourceText)
        coordinator.beginSession(isOnboardingSample: viewModel.isOnboardingSample)
        wire(viewModel, to: coordinator)

        viewModel.start()
        clock.advance(by: 5)

        XCTAssertEqual(viewModel.playbackMode, .originalFinished)
        XCTAssertEqual(coordinator.sessions.count, 1)
        let session = try XCTUnwrap(coordinator.sessions.first)
        XCTAssertEqual(session.characterCount, 5)
        XCTAssertEqual(session.wordsPerMinute, 300)
        // Four 0.2 s intervals; the last chunk has no interval of its own.
        XCTAssertEqual(session.readingSeconds, 0.8, accuracy: accuracy)
        XCTAssertEqual(session.skippedCharacterCount, 0)
        XCTAssertEqual(session.quizAttempts, [])
        XCTAssertEqual(session.effectiveCharactersPerMinute, 375)

        // The file holds only the numeric fields, and never the source text.
        let data = try Data(contentsOf: store.fileURL)
        let objects = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(objects.count, 1)
        XCTAssertEqual(Set(objects[0].keys), [
            "finishedAt", "characterCount", "wordsPerMinute",
            "readingSeconds", "skippedCharacterCount", "quizAttempts",
        ])
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("秘密"))
    }

    // MARK: Acceptance 2: closing early saves nothing and discards a quiz taken before the close

    func testClosingEarlySavesNothingAndDiscardsQuizTakenBeforeIt() async throws {
        let coordinator = HistoryCoordinator(store: store)
        let (viewModel, clock) = makeViewModel(chunks: sourceChunks, source: sourceText)
        viewModel.aiHooks.quiz = { _, _ in sampleQuiz }
        coordinator.beginSession(isOnboardingSample: false)
        wire(viewModel, to: coordinator)

        viewModel.start()
        clock.advance(by: 0.5)
        await takeQuiz(viewModel, answers: [keyA, keyB, keyC])
        XCTAssertEqual(coordinator.pendingQuizAttempts, [QuizAttempt(correctCount: 3, questionCount: 3)])

        viewModel.close()
        coordinator.endSession()

        XCTAssertEqual(coordinator.sessions.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))

        // The next reading does not inherit the discarded quiz.
        let (next, nextClock) = makeViewModel(chunks: sourceChunks, source: sourceText)
        coordinator.beginSession(isOnboardingSample: false)
        wire(next, to: coordinator)
        next.start()
        nextClock.advance(by: 5)

        XCTAssertEqual(coordinator.sessions.count, 1)
        XCTAssertEqual(coordinator.sessions.first?.quizAttempts, [])
    }

    func testQuizTakenBeforeTheOriginalFinishesIsKeptWhenItFinishes() async throws {
        let coordinator = HistoryCoordinator(store: store)
        let (viewModel, clock) = makeViewModel(chunks: sourceChunks, source: sourceText)
        viewModel.aiHooks.quiz = { _, _ in sampleQuiz }
        coordinator.beginSession(isOnboardingSample: false)
        wire(viewModel, to: coordinator)

        viewModel.start()
        clock.advance(by: 0.5)
        await takeQuiz(viewModel, answers: [keyA, keyB, keyC])
        XCTAssertEqual(coordinator.sessions.count, 0, "nothing is saved until the original text finishes")

        // A quiz leaves the reading paused; space resumes it.
        viewModel.handleKeyCode(keyNext, isARepeat: false)
        clock.advance(by: 5)
        XCTAssertEqual(viewModel.playbackMode, .originalFinished)
        XCTAssertEqual(coordinator.sessions.count, 1)
        XCTAssertEqual(
            coordinator.sessions.first?.quizAttempts,
            [QuizAttempt(correctCount: 3, questionCount: 3)]
        )
        XCTAssertEqual(coordinator.pendingQuizAttempts, [])
    }

    // MARK: Acceptance 3: onboarding sample never enters history

    func testOnboardingSampleSavesNoSession() {
        let coordinator = HistoryCoordinator(store: store)
        let (viewModel, clock) = makeViewModel(chunks: sourceChunks, isOnboardingSample: true, source: sourceText)
        coordinator.beginSession(isOnboardingSample: viewModel.isOnboardingSample)
        wire(viewModel, to: coordinator)

        viewModel.start()
        clock.advance(by: 5)

        XCTAssertEqual(viewModel.playbackMode, .originalFinished)
        XCTAssertEqual(coordinator.sessions.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    func testQuizDuringOnboardingSampleDoesNotLeakIntoPreviousRealSession() async throws {
        let coordinator = HistoryCoordinator(store: store)

        let (real, realClock) = makeViewModel(chunks: sourceChunks, source: sourceText)
        coordinator.beginSession(isOnboardingSample: false)
        wire(real, to: coordinator)
        real.start()
        realClock.advance(by: 5)
        XCTAssertEqual(coordinator.sessions.count, 1)
        coordinator.endSession()
        real.close()

        let (sample, sampleClock) = makeViewModel(chunks: sourceChunks, isOnboardingSample: true, source: sourceText)
        sample.aiHooks.quiz = { _, _ in sampleQuiz }
        coordinator.beginSession(isOnboardingSample: true)
        wire(sample, to: coordinator)
        sample.start()
        sampleClock.advance(by: 5)
        await takeQuiz(sample, answers: [keyA, keyB, keyC])

        XCTAssertEqual(coordinator.sessions.count, 1)
        XCTAssertEqual(coordinator.sessions.first?.quizAttempts, [])
        XCTAssertEqual(coordinator.pendingQuizAttempts, [])
    }

    // MARK: Acceptance 4: a summary never creates a session

    func testSummaryOnlyCompletionCreatesNoSession() async throws {
        let coordinator = HistoryCoordinator(store: store)
        let clock = ManualClock()
        let viewModel = try XCTUnwrap(ReaderViewModel(
            sourceText: "本文です",
            chunker: ClosureChunker { $0.contains("要約") ? ["要", "約"] : ["あ", "い", "う"] },
            clock: clock
        ))
        viewModel.aiHooks.summary = { _ in "**要約** です" }
        coordinator.beginSession(isOnboardingSample: false)
        wire(viewModel, to: coordinator)

        viewModel.start()
        viewModel.summarize()
        let playing = await waitUntil { viewModel.playbackMode == .summary }
        XCTAssertTrue(playing)
        clock.advance(by: 5)

        XCTAssertEqual(viewModel.playbackMode, .summaryFinished)
        XCTAssertEqual(coordinator.sessions.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    // MARK: Acceptance 5: two quizzes on one finished reading attach to the same session

    func testTwoQuizzesOnOneFinishedSessionAttachToTheSameSession() async throws {
        let coordinator = HistoryCoordinator(store: store)
        let (viewModel, clock) = makeViewModel(chunks: sourceChunks, source: sourceText)
        viewModel.aiHooks.quiz = { _, _ in sampleQuiz }
        coordinator.beginSession(isOnboardingSample: false)
        wire(viewModel, to: coordinator)

        viewModel.start()
        clock.advance(by: 5)
        XCTAssertEqual(viewModel.playbackMode, .originalFinished)

        await takeQuiz(viewModel, answers: [keyA, keyB, keyC]) // 3 / 3
        await takeQuiz(viewModel, answers: [keyA, keyC, keyC]) // 2 / 3

        XCTAssertEqual(coordinator.sessions.count, 1)
        XCTAssertEqual(coordinator.sessions.first?.quizAttempts, [
            QuizAttempt(correctCount: 3, questionCount: 3),
            QuizAttempt(correctCount: 2, questionCount: 3),
        ])

        let rows = dataRows(try coordinator.exportCSV())
        XCTAssertEqual(rows.count, 2, "one row per quiz attempt, both for the same session")
        XCTAssertTrue(rows[0].hasSuffix(",1,3,3"))
        XCTAssertTrue(rows[1].hasSuffix(",2,2,3"))
    }

    // MARK: Acceptance 6: CSV has no source text and the effective-speed column

    func testExportedCSVHasNoSourceTextAndEffectiveSpeedMatchesFormula() throws {
        let coordinator = HistoryCoordinator(store: store)
        coordinator.recordSessionCompletion(ReaderSessionResult(
            session: ReadingSession(
                finishedAt: finishedAt,
                characterCount: 1000,
                wordsPerMinute: 300,
                readingSeconds: 42.3,
                skippedCharacterCount: 130,
                quizAttempts: []
            ),
            isOnboardingSample: false
        ))

        let csv = try coordinator.exportCSV()
        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0], "finished_at,character_count,words_per_minute,reading_seconds,skipped_characters,effective_characters_per_minute,quiz_attempt,quiz_correct,quiz_questions")

        // (1000 - 130) characters shown in 42.3 s, per minute: 1234.04..., rounded.
        let expected = Int((Double(1000 - 130) / 42.3 * 60).rounded())
        XCTAssertEqual(expected, 1234)
        XCTAssertEqual(lines[1], "2027-01-15T08:00:00Z,1000,300,42.3,130,1234,,,")
        XCTAssertFalse(csv.contains("秘密"))
    }

    func testWriteCSVWritesTheSameUTF8TextAsExport() throws {
        let coordinator = HistoryCoordinator(store: store)
        coordinator.recordSessionCompletion(ReaderSessionResult(
            session: ReadingSession(
                finishedAt: finishedAt,
                characterCount: 10,
                wordsPerMinute: 300,
                readingSeconds: 2,
                skippedCharacterCount: 0,
                quizAttempts: []
            ),
            isOnboardingSample: false
        ))
        let destination = directory.appendingPathComponent("export.csv")

        try coordinator.writeCSV(to: destination)

        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), try coordinator.exportCSV())
    }

    // MARK: Acceptance 7: Delete All wipes the file and the in-memory sessions

    func testDeleteAllWipesFileAndMemory() throws {
        let coordinator = HistoryCoordinator(store: store)
        coordinator.recordSessionCompletion(completion(makeSession()))
        coordinator.recordSessionCompletion(completion(makeSession()))
        XCTAssertEqual(coordinator.sessions.count, 2)

        try coordinator.deleteAll()

        XCTAssertEqual(coordinator.sessions.count, 0)
        XCTAssertNil(coordinator.activeSessionIndex)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
        XCTAssertEqual(try store.load().count, 0)
        XCTAssertEqual(HistoryCoordinator(store: store).sessions.count, 0)
    }

    func testOpenReaderQuizAfterDeleteAllDoesNotAttachToTheDeletedSession() throws {
        let coordinator = HistoryCoordinator(store: store)
        coordinator.recordSessionCompletion(completion(makeSession()))
        try coordinator.deleteAll()

        coordinator.recordQuizAttempt(QuizAttempt(correctCount: 1, questionCount: 3))

        XCTAssertEqual(coordinator.sessions.count, 0)
        XCTAssertEqual(coordinator.pendingQuizAttempts, [QuizAttempt(correctCount: 1, questionCount: 3)])
    }

    // MARK: Failures are reported, not thrown into the Reader

    func testSaveFailureIsReportedAndNothingIsRecorded() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // A file where the history folder should be makes every save fail.
        let blocker = directory.appendingPathComponent("blocker")
        FileManager.default.createFile(atPath: blocker.path, contents: Data())
        let broken = HistoryCoordinator(
            store: ReadingHistoryStore(fileURL: blocker.appendingPathComponent("history.json"))
        )

        broken.recordSessionCompletion(completion(makeSession()))

        XCTAssertEqual(broken.lastErrorMessage, HistoryFailure.save.message)
        XCTAssertEqual(broken.sessions.count, 0)
        XCTAssertNil(broken.activeSessionIndex)
    }

    // MARK: Summary numbers

    func testSummaryAveragesAndLatestQuizAccuracy() {
        let sessions = [
            ReadingSession(
                finishedAt: finishedAt,
                characterCount: 1000,
                wordsPerMinute: 300,
                readingSeconds: 42.3,
                skippedCharacterCount: 130,
                quizAttempts: [QuizAttempt(correctCount: 1, questionCount: 3)]
            ),
            ReadingSession(
                finishedAt: finishedAt.addingTimeInterval(60),
                characterCount: 600,
                wordsPerMinute: 400,
                readingSeconds: 30,
                skippedCharacterCount: 0,
                quizAttempts: [
                    QuizAttempt(correctCount: 2, questionCount: 3),
                    QuizAttempt(correctCount: 3, questionCount: 3),
                ]
            ),
        ]

        let summary = ReadingHistorySummary(sessions: sessions)

        XCTAssertEqual(summary.totalSessions, 2)
        XCTAssertEqual(summary.speedPoints.map(\.effectiveCharactersPerMinute), [1234, 1200])
        XCTAssertEqual(summary.averageEffectiveCharactersPerMinute, 1217)
        XCTAssertEqual(summary.averageWordsPerMinute, 350)
        XCTAssertEqual(summary.quizPoints.count, 3)
        XCTAssertEqual(summary.latestQuizAccuracy ?? -1, 1.0, accuracy: accuracy)
    }

    func testEmptySummaryHasNoAverages() {
        let summary = ReadingHistorySummary(sessions: [])

        XCTAssertEqual(summary.totalSessions, 0)
        XCTAssertNil(summary.averageEffectiveCharactersPerMinute)
        XCTAssertNil(summary.averageWordsPerMinute)
        XCTAssertNil(summary.latestQuizAccuracy)
    }

    // MARK: Window

    func testHistoryWindowIsCreatedOnceAndReused() {
        let controller = HistoryWindowController(coordinator: HistoryCoordinator(store: store))
        XCTAssertNil(controller.window)

        controller.show()
        let first = controller.window
        XCTAssertNotNil(first)
        XCTAssertEqual(first?.isReleasedWhenClosed, false)

        controller.close()
        controller.show()
        XCTAssertTrue(controller.window === first)
        controller.close()
    }

    // MARK: Helpers

    private func wire(_ viewModel: ReaderViewModel, to coordinator: HistoryCoordinator) {
        viewModel.onSessionCompleted = { coordinator.recordSessionCompletion($0) }
        viewModel.onQuizCompleted = { coordinator.recordQuizAttempt($0) }
    }

    /// Starts a quiz from the Reader, answers each question and moves past it.
    private func takeQuiz(_ viewModel: ReaderViewModel, answers: [UInt16]) async {
        viewModel.handleKeyCode(keyQuiz, isARepeat: false)
        let ready = await waitUntil { viewModel.playbackMode == .quiz }
        XCTAssertTrue(ready, "the quiz should be ready")
        for key in answers {
            viewModel.handleKeyCode(key, isARepeat: false)
            viewModel.handleKeyCode(keyNext, isARepeat: false)
        }
    }

    private func makeSession(
        characterCount: Int = 5,
        wordsPerMinute: Int = 300,
        readingSeconds: Double = 0.8,
        skipped: Int = 0
    ) -> ReadingSession {
        ReadingSession(
            finishedAt: finishedAt,
            characterCount: characterCount,
            wordsPerMinute: wordsPerMinute,
            readingSeconds: readingSeconds,
            skippedCharacterCount: skipped,
            quizAttempts: []
        )
    }

    private func completion(_ session: ReadingSession) -> ReaderSessionResult {
        ReaderSessionResult(session: session, isOnboardingSample: false)
    }

    /// The CSV lines after the header, without the trailing empty line.
    private func dataRows(_ csv: String) -> [String] {
        Array(csv.split(separator: "\n").dropFirst()).map(String.init)
    }
}
