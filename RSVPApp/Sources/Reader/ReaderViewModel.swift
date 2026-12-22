import AppKit
import Foundation
import Observation
import RSVPCore

/// Same modes as the retired AppKit reader.
enum ReaderPlaybackMode: Equatable {
    case original
    case originalFinished
    case generatingSummary
    case generatingDiagram
    case generatingQuiz
    case summary
    case summaryFinished
    case summaryFailed
    case quiz
    case quizError
    case closed
}

/// Drives one reading session: the chunk timeline, pause/speed/seek, and the
/// summary, diagram and quiz actions. Timing behavior is a port of the legacy
/// `RSVPController` on top of `RSVPCore.ReadingTiming`.
@MainActor
@Observable
final class ReaderViewModel {
    // MARK: Session data

    let originalText: String
    /// The built-in onboarding sample is not a real reading and must not enter history.
    let isOnboardingSample: Bool

    // MARK: Display state (observed by the view)

    private(set) var playbackMode: ReaderPlaybackMode = .original
    private(set) var tokens: [String]
    private(set) var currentIndex = 0
    private(set) var wordsPerMinute: Int
    private(set) var isPaused = false
    /// Whether the "paused" indicator shows (the legacy `displayView.isPaused`).
    private(set) var showsPausedIndicator = false
    private(set) var displayText: String
    private(set) var statusText = ""
    /// Replaces the `MM:SS / MM:SS` readout (quiz progress, empty while generating).
    private(set) var progressOverride: String?
    private(set) var focusHighlightEnabled = true
    private(set) var quizContent: ReaderQuizContent?
    var appearance: ReaderAppearance
    var locale: Locale = .current
    @ObservationIgnored var localizedBundle: Bundle = .main

    private func localized(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: localizedBundle)
    }

    // MARK: History inputs

    /// Seconds a chunk of the original text was actually advancing (pauses excluded).
    private(set) var activeReadingSeconds: TimeInterval = 0
    /// Characters of chunks never shown because of a forward seek in the original text.
    private(set) var skippedCharacterCount = 0

    // MARK: Hooks

    @ObservationIgnored var aiHooks: ReaderAIHooks = .none
    /// Called once when the original text has been read to its end (or seeked to it).
    @ObservationIgnored var onSessionCompleted: ((ReaderSessionResult) -> Void)?
    /// Called when every question of a quiz has been answered and the quiz is dismissed.
    @ObservationIgnored var onQuizCompleted: ((QuizAttempt) -> Void)?
    /// Called for Esc; the window controller closes the window.
    @ObservationIgnored var onCloseRequested: (() -> Void)?
    @ObservationIgnored var openURL: (URL) -> Bool = { NSWorkspace.shared.open($0) }

    // MARK: Private state

    @ObservationIgnored private let chunker: any ReaderChunking
    @ObservationIgnored private let clock: any ReaderClock
    @ObservationIgnored private let diagramStoreFactory: () throws -> DiagramTempStore
    @ObservationIgnored private var diagramStore: DiagramTempStore?

    @ObservationIgnored private var tokenStartTimes: [TimeInterval] = []
    @ObservationIgnored private var tokenIntervals: [TimeInterval] = []
    @ObservationIgnored private var totalReadingTime: TimeInterval = 0
    @ObservationIgnored private var timerHandle: (any ReaderTimerHandle)?
    @ObservationIgnored private var currentIntervalDuration: TimeInterval = 0
    @ObservationIgnored private var currentIntervalElapsed: TimeInterval = 0
    @ObservationIgnored private var intervalStartedAt: Date?
    @ObservationIgnored private var maximumShownIndex = 0
    @ObservationIgnored private var sessionReported = false
    @ObservationIgnored private var started = false

    @ObservationIgnored private var summaryAttempted = false
    @ObservationIgnored private var operationID = 0
    @ObservationIgnored private var summaryTask: Task<Void, Never>?
    @ObservationIgnored private var diagramTask: Task<Void, Never>?
    @ObservationIgnored private var quizTask: Task<Void, Never>?
    @ObservationIgnored private var diagramReturnMode: ReaderPlaybackMode?
    @ObservationIgnored private var quizSession: QuizSession?
    @ObservationIgnored private var quizReturnState: QuizReturnState?
    @ObservationIgnored private var quizFailureDetail: String?
    @ObservationIgnored private var quizDiagnosticExcerpt: String?
    @ObservationIgnored private var quizTargetCount = 0
    @ObservationIgnored private var isShowingQuizDiagnostic = false

    private struct QuizReturnState {
        var playbackMode: ReaderPlaybackMode
        var wasPaused: Bool
        var currentIntervalElapsed: TimeInterval
    }

    /// Returns `nil` when no readable chunk remains after cleaning the text.
    init?(
        sourceText: String,
        chunker: any ReaderChunking,
        wordsPerMinute: Int = ReadingTiming.defaultWordsPerMinute,
        isOnboardingSample: Bool = false,
        appearance: ReaderAppearance = ReaderAppearance(),
        clock: any ReaderClock = SystemReaderClock(),
        diagramStoreFactory: @escaping () throws -> DiagramTempStore = { try DiagramTempStore() }
    ) {
        let tokens = chunker.chunks(for: sourceText)
        guard let first = tokens.first else { return nil }

        self.originalText = sourceText
        self.isOnboardingSample = isOnboardingSample
        self.tokens = tokens
        self.displayText = first
        self.wordsPerMinute = ReadingTiming.clamped(wordsPerMinute)
        self.appearance = appearance
        self.chunker = chunker
        self.clock = clock
        self.diagramStoreFactory = diagramStoreFactory
        rebuildTimeline()
    }

    // MARK: Lifecycle

    /// Starts playback of the first chunk. Idempotent.
    func start() {
        guard !started, playbackMode == .original else { return }
        started = true
        scheduleCurrentToken()
    }

    /// Stops everything: timers, AI work, quiz state, the diagram directory.
    /// Idempotent. Does not report a session (only a finished reading is reported).
    func close() {
        guard playbackMode != .closed else { return }
        cancelTimer()
        endRunningInterval()
        summaryTask?.cancel()
        summaryTask = nil
        diagramTask?.cancel()
        diagramTask = nil
        quizTask?.cancel()
        quizTask = nil
        operationID += 1
        playbackMode = .closed
        quizSession = nil
        quizReturnState = nil
        quizFailureDetail = nil
        quizDiagnosticExcerpt = nil
        isShowingQuizDiagnostic = false
        quizContent = nil
        diagramStore?.cleanup()
        diagramStore = nil
    }

    // MARK: Readouts

    var currentPosition: TimeInterval { currentReadingPosition() }
    var totalDuration: TimeInterval { totalReadingTime }

    /// `MM:SS / MM:SS`, or the override text while a quiz or generation is showing.
    var progressText: String {
        if let progressOverride { return progressOverride }
        return "\(Self.formattedDuration(currentReadingPosition())) / \(Self.formattedDuration(totalReadingTime))"
    }

    var speedText: String {
        String(format: localized("reader.wpm"), wordsPerMinute)
    }

    /// What VoiceOver reads for the speed readout: the visible "300 WPM" spelled out.
    var speedAccessibilityValue: String {
        String(format: localized("reader.a11y.speed.value"), wordsPerMinute)
    }

    /// What VoiceOver reads for the progress readout: the same text as on screen.
    var progressAccessibilityValue: String { progressText }

    static func formattedDuration(_ duration: TimeInterval) -> String {
        let totalSeconds = max(0, Int(duration.rounded(.down)))
        return String(format: "%02d:%02d", totalSeconds / 60, totalSeconds % 60)
    }

    // MARK: Keys

    /// Handles a physical key. Returns whether the key was consumed.
    /// Only speed and seek keys (and Esc) honor key repeat.
    @discardableResult
    func handleKeyCode(_ keyCode: UInt16, isARepeat: Bool) -> Bool {
        guard let action = ReaderKeyAction.action(for: keyCode) else { return false }
        if showsHelp, action != .help {
            if !isARepeat { toggleHelp() }
            // Esc and Space only dismiss the help; any other key also does its own job.
            if action == .escape || action == .pause { return true }
        }
        switch action {
        case .escape:
            requestClose()
        case .pause:
            if !isARepeat { togglePause() }
        case .summary:
            if !isARepeat { summarize() }
        case .diagram:
            if !isARepeat { createDiagram() }
        case .quiz:
            if !isARepeat { startQuiz() }
        case let .quizAnswer(choice):
            if !isARepeat { answerQuiz(with: choice) }
        case .diagnostics:
            if !isARepeat { toggleQuizDiagnostic() }
        case .speech:
            if !isARepeat { toggleSpeech() }
        case .help:
            if !isARepeat { toggleHelp() }
        case let .speedChange(change):
            changeSpeed(by: change)
        case let .seek(seconds):
            seek(by: seconds)
        }
        return true
    }

    func requestClose() {
        if let onCloseRequested {
            onCloseRequested()
        } else {
            close()
        }
    }

    // MARK: Shortcut help

    /// The list of keys, shown over the text. Reading waits while it is open.
    private(set) var showsHelp = false
    @ObservationIgnored private var helpPausedReading = false

    func toggleHelp() {
        guard playbackMode != .closed else { return }
        showsHelp.toggle()
        if showsHelp {
            guard playbackMode == .original || playbackMode == .summary, !isPaused else { return }
            togglePause()
            helpPausedReading = isPaused
        } else {
            if helpPausedReading, isPaused { togglePause() }
            helpPausedReading = false
        }
    }

    // MARK: Pause

    func togglePause() {
        switch playbackMode {
        case .generatingSummary, .generatingDiagram, .generatingQuiz, .originalFinished, .summaryFinished, .closed:
            return
        case .quiz:
            advanceQuiz()
            return
        case .quizError:
            let shouldResume = quizReturnState?.wasPaused == false
            restoreAfterQuiz(status: "", resumePlayback: shouldResume)
            return
        case .summaryFailed:
            playbackMode = .original
            isPaused = false
            showsPausedIndicator = false
            statusText = ""
            displayText = tokens[currentIndex]
            progressOverride = nil
            scheduleCurrentToken()
            return
        case .original, .summary:
            break
        }

        if isPaused {
            isPaused = false
            showsPausedIndicator = false
            scheduleCurrentToken()
            return
        }

        guard timerHandle != nil || speaking else { return }
        currentIntervalElapsed = currentIntervalElapsedNow()
        cancelTimer()
        endRunningInterval()
        isPaused = true
        showsPausedIndicator = true
        progressOverride = nil
    }

    @ObservationIgnored var speech: (any ReaderSpeech)?
    @ObservationIgnored var speechFactory: () -> any ReaderSpeech = { AppleReaderSpeech() }
    @ObservationIgnored private var speechGeneration = 0
    @ObservationIgnored private var speaking = false

    /// Turns the voice on or off for this Reader, like the speed keys. The setting stays as it is.
    func toggleSpeech() {
        guard isPlaybackMode else { return }
        let shouldResume = timerHandle != nil || speaking
        cancelTimer()
        endRunningInterval()
        currentIntervalElapsed = 0
        speech = speech == nil ? speechFactory() : nil
        statusText = localized(speech == nil ? "reader.speech.off" : "reader.speech.on")
        if shouldResume { scheduleCurrentToken() }
    }

    private func speak(_ output: any ReaderSpeech) {
        cancelTimer()
        endRunningInterval()
        let phrase = SpeechPhrase(tokens: tokens, start: currentIndex,
                                  fallback: locale.language.languageCode?.identifier == "ja" ? .japanese : .english)
        let generation = speechGeneration
        if statusText == localized("reader.speech.failed") { statusText = "" }
        speaking = true
        intervalStartedAt = clock.now
        currentIntervalElapsed = 0
        progressOverride = nil
        output.speak(phrase, wpm: wordsPerMinute) { [weak self] event in
            guard let self, self.speechGeneration == generation else { return }
            switch event {
            case .position(let offset):
                self.showSpokenToken(phrase.index(at: offset))
            case .finished:
                self.showSpokenToken(phrase.end - 1)
                if phrase.end < self.tokens.count {
                    self.advanceToken()
                } else {
                    self.finishReading()
                }
            case .failed:
                self.cancelTimer()
                self.endRunningInterval()
                self.statusText = self.localized("reader.speech.failed")
                self.isPaused = true
                self.showsPausedIndicator = true
            }
        }
    }

    private func showSpokenToken(_ index: Int) {
        guard index >= currentIndex else { return }
        currentIndex = index
        maximumShownIndex = max(maximumShownIndex, index)
        displayText = tokens[index]
        currentIntervalDuration = tokenIntervals[index]
    }

    private func finishReading() {
        cancelTimer()
        endRunningInterval()
        let isSummary = playbackMode == .summary
        playbackMode = isSummary ? .summaryFinished : .originalFinished
        progressOverride = nil
        if !isSummary { reportSessionCompleted() }
    }

    // MARK: Timeline

    private func cancelTimer() {
        speechGeneration += 1
        if speaking {
            speaking = false
            speech?.stop()
        }
        timerHandle?.cancel()
        timerHandle = nil
    }

    /// Ends the running interval, adding its time to the reading total when
    /// the original text is playing.
    private func endRunningInterval() {
        guard let start = intervalStartedAt else { return }
        if playbackMode == .original {
            activeReadingSeconds += max(0, clock.now.timeIntervalSince(start))
        }
        intervalStartedAt = nil
    }

    private func scheduleCurrentToken() {
        guard playbackMode == .original || playbackMode == .summary else { return }
        guard !isPaused else { return }
        if let speech {
            speak(speech)
            return
        }
        guard currentIndex + 1 < tokens.count else {
            finishReading()
            return
        }

        cancelTimer()
        endRunningInterval()
        currentIntervalDuration = tokenIntervals[currentIndex]
        let remaining = max(0, currentIntervalDuration - currentIntervalElapsed)
        intervalStartedAt = clock.now
        progressOverride = nil
        timerHandle = clock.schedule(after: remaining) { [weak self] in
            self?.advanceToken()
        }
    }

    private func advanceToken() {
        timerHandle = nil
        endRunningInterval()
        currentIntervalElapsed = 0
        currentIndex += 1
        maximumShownIndex = max(maximumShownIndex, currentIndex)
        displayText = tokens[currentIndex]
        progressOverride = nil
        scheduleCurrentToken()
    }

    private func rebuildTimeline(from startIndex: Int = 0) {
        if tokenIntervals.count != tokens.count {
            tokenIntervals = Array(repeating: 0, count: tokens.count)
        }
        for index in startIndex..<tokens.count {
            tokenIntervals[index] = index + 1 < tokens.count
                ? ReadingTiming.displayDuration(for: tokens[index], wordsPerMinute: wordsPerMinute)
                : 0
        }

        tokenStartTimes.removeAll(keepingCapacity: true)
        var elapsed: TimeInterval = 0
        for interval in tokenIntervals {
            tokenStartTimes.append(elapsed)
            elapsed += interval
        }
        totalReadingTime = elapsed
        currentIntervalDuration = tokenIntervals[currentIndex]
    }

    private func currentIntervalElapsedNow() -> TimeInterval {
        if speaking { return 0 }
        let activeTime = intervalStartedAt.map { clock.now.timeIntervalSince($0) } ?? 0
        return min(currentIntervalDuration, max(0, currentIntervalElapsed + activeTime))
    }

    private func currentReadingPosition() -> TimeInterval {
        guard currentIndex + 1 < tokens.count else { return totalReadingTime }
        return min(totalReadingTime, tokenStartTimes[currentIndex] + currentIntervalElapsedNow())
    }

    private var isPlaybackMode: Bool {
        playbackMode == .original || playbackMode == .originalFinished
            || playbackMode == .summary || playbackMode == .summaryFinished
    }

    // MARK: Speed

    func changeSpeed(by change: Int) {
        guard isPlaybackMode else { return }

        let updatedSpeed = ReadingTiming.clamped(wordsPerMinute + change)
        guard updatedSpeed != wordsPerMinute else { return }

        let oldFraction = currentIntervalDuration > 0
            ? currentIntervalElapsedNow() / currentIntervalDuration
            : 0
        let shouldResumeTimer = timerHandle != nil || speaking
        cancelTimer()
        endRunningInterval()

        wordsPerMinute = updatedSpeed
        rebuildTimeline(from: currentIndex)
        currentIntervalElapsed = currentIntervalDuration * min(1, max(0, oldFraction))

        if shouldResumeTimer {
            scheduleCurrentToken()
        } else {
            progressOverride = nil
        }
    }

    // MARK: Seek

    func seek(by seconds: TimeInterval) {
        guard isPlaybackMode else { return }

        let isSummary = playbackMode == .summary || playbackMode == .summaryFinished
        let target = min(totalReadingTime, max(0, currentReadingPosition() + seconds))
        cancelTimer()
        endRunningInterval()

        if target >= totalReadingTime {
            currentIndex = tokens.count - 1
            playbackMode = isSummary ? .summaryFinished : .originalFinished
            rebuildTimeline(from: currentIndex)
            currentIntervalDuration = tokenIntervals[currentIndex]
            currentIntervalElapsed = 0
        } else {
            playbackMode = isSummary ? .summary : .original
            let nextTokenIndex = tokenStartTimes.firstIndex(where: { $0 > target }) ?? tokens.count - 1
            let targetIndex = max(0, nextTokenIndex - 1)
            let oldDuration = tokenIntervals[targetIndex]
            let progressFraction = oldDuration > 0
                ? (target - tokenStartTimes[targetIndex]) / oldDuration
                : 0
            currentIndex = targetIndex
            rebuildTimeline(from: currentIndex)
            currentIntervalDuration = tokenIntervals[currentIndex]
            currentIntervalElapsed = currentIntervalDuration * min(1, max(0, progressFraction))
        }

        if !isSummary { recordShown(upTo: currentIndex) }
        displayText = tokens[currentIndex]
        progressOverride = nil
        if playbackMode == .originalFinished { reportSessionCompleted() }
        if !isPaused {
            scheduleCurrentToken()
        }
    }

    /// Chunks the reader jumped over and never displayed count as skipped.
    private func recordShown(upTo index: Int) {
        if index > maximumShownIndex + 1 {
            for skipped in (maximumShownIndex + 1)..<index {
                skippedCharacterCount += tokens[skipped].count
            }
        }
        maximumShownIndex = max(maximumShownIndex, index)
    }

    private func reportSessionCompleted() {
        guard !sessionReported else { return }
        sessionReported = true
        let session = ReadingSession(
            finishedAt: clock.now,
            characterCount: TextCleaner.removingURLs(from: originalText).count,
            wordsPerMinute: wordsPerMinute,
            readingSeconds: activeReadingSeconds,
            skippedCharacterCount: skippedCharacterCount,
            quizAttempts: [],
            speechEnabled: speech != nil
        )
        onSessionCompleted?(ReaderSessionResult(session: session, isOnboardingSample: isOnboardingSample))
    }

    // MARK: Summary

    func summarize() {
        guard !summaryAttempted, playbackMode == .original || playbackMode == .originalFinished else { return }

        summaryAttempted = true
        currentIntervalElapsed = currentIntervalElapsedNow()
        cancelTimer()
        endRunningInterval()
        isPaused = false
        showsPausedIndicator = false
        playbackMode = .generatingSummary
        displayText = localized("reader.summary.generating")
        progressOverride = ""
        statusText = ""

        guard let handler = aiHooks.summary else {
            showSummaryFailure(detail: ReaderAIError.unavailable(in: localizedBundle).detail)
            return
        }

        operationID += 1
        let id = operationID
        let source = originalText
        summaryTask = Task { [weak self] in
            let result: Result<String, Error>
            do {
                result = .success(try await handler(source))
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled else { return }
            self?.finishSummary(result, id: id)
        }
    }

    private func finishSummary(_ result: Result<String, Error>, id: Int) {
        guard id == operationID, playbackMode == .generatingSummary else { return }
        summaryTask = nil

        switch result {
        case let .failure(error):
            showSummaryFailure(detail: failureDetail(for: error).detail)
        case let .success(output):
            let summaryTokens = chunker.chunks(for: TextCleaner.removingMarkdownSyntax(from: output))
            guard !summaryTokens.isEmpty else {
                showSummaryFailure(detail: localized("reader.summary.empty"))
                return
            }

            tokens = summaryTokens
            tokenStartTimes.removeAll()
            tokenIntervals.removeAll()
            currentIndex = 0
            currentIntervalElapsed = 0
            intervalStartedAt = nil
            isPaused = false
            playbackMode = .summary
            showsPausedIndicator = false
            statusText = ""
            displayText = summaryTokens[0]
            progressOverride = nil
            rebuildTimeline()
            scheduleCurrentToken()
        }
    }

    private func showSummaryFailure(detail: String) {
        playbackMode = .summaryFailed
        showsPausedIndicator = false
        displayText = localized("reader.summary.failed")
        statusText = detail
        progressOverride = nil
    }

    // MARK: Diagram

    func createDiagram() {
        guard diagramTask == nil,
              playbackMode == .original || playbackMode == .originalFinished
                || playbackMode == .summary || playbackMode == .summaryFinished
                || playbackMode == .summaryFailed
        else { return }

        let store: DiagramTempStore
        if let diagramStore {
            store = diagramStore
        } else if let created = try? diagramStoreFactory() {
            diagramStore = created
            store = created
        } else {
            statusText = localized("reader.diagram.storageUnavailable")
            return
        }

        diagramReturnMode = playbackMode
        currentIntervalElapsed = currentIntervalElapsedNow()
        cancelTimer()
        endRunningInterval()
        isPaused = true
        showsPausedIndicator = true
        playbackMode = .generatingDiagram
        displayText = localized("reader.diagram.generating")
        progressOverride = ""
        statusText = ""
        store.removeHTML()

        guard let handler = aiHooks.diagram else {
            restoreAfterDiagram(status: diagramFailureStatus(ReaderAIError.unavailable(in: localizedBundle).detail))
            return
        }

        operationID += 1
        let id = operationID
        let source = originalText
        diagramTask = Task { [weak self] in
            let result: Result<String, Error>
            do {
                result = .success(try await handler(source))
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled else { return }
            self?.finishDiagram(result, id: id)
        }
    }

    private func finishDiagram(_ result: Result<String, Error>, id: Int) {
        guard id == operationID, playbackMode == .generatingDiagram, let store = diagramStore else { return }
        diagramTask = nil

        switch result {
        case let .failure(error):
            restoreAfterDiagram(status: diagramFailureStatus(failureDetail(for: error).detail))
        case let .success(rawHTML):
            let html: String
            do {
                html = try DiagramHTMLValidator.prepare(rawHTML)
            } catch DiagramHTMLError.tooLarge {
                restoreAfterDiagram(status: diagramFailureStatus(localized("reader.diagram.tooLarge")))
                return
            } catch {
                restoreAfterDiagram(status: diagramFailureStatus(localized("reader.diagram.invalidHTML")))
                return
            }
            let url: URL
            do {
                url = try store.save(html)
            } catch {
                restoreAfterDiagram(status: diagramFailureStatus(localized("reader.diagram.writeFailed")))
                return
            }
            guard openURL(url) else {
                store.removeHTML()
                restoreAfterDiagram(status: localized("reader.diagram.openFailed"))
                return
            }
            restoreAfterDiagram(status: localized("reader.diagram.opened"))
        }
    }

    private func diagramFailureStatus(_ detail: String) -> String {
        String(format: localized("reader.diagram.failed"), detail)
    }

    private func restoreAfterDiagram(status: String) {
        let previousMode = diagramReturnMode ?? .original
        diagramReturnMode = nil
        diagramTask = nil
        playbackMode = previousMode
        isPaused = true
        showsPausedIndicator = true
        statusText = status
        displayText = tokens[currentIndex]
        progressOverride = nil
    }

    // MARK: Quiz

    func startQuiz() {
        guard quizTask == nil, quizSession == nil, quizReturnState == nil, isPlaybackMode else { return }

        let returnState = QuizReturnState(
            playbackMode: playbackMode,
            wasPaused: isPaused,
            currentIntervalElapsed: currentIntervalElapsedNow()
        )
        quizReturnState = returnState
        quizFailureDetail = nil
        quizDiagnosticExcerpt = nil
        isShowingQuizDiagnostic = false
        currentIntervalElapsed = returnState.currentIntervalElapsed
        cancelTimer()
        endRunningInterval()
        isPaused = true
        playbackMode = .generatingQuiz
        showsPausedIndicator = false
        focusHighlightEnabled = false
        quizContent = nil
        displayText = localized("reader.quiz.generating")
        progressOverride = ""
        statusText = localized("reader.quiz.generatingDetail")

        guard let handler = aiHooks.quiz else {
            showQuizFailure(detail: ReaderAIError.unavailable(in: localizedBundle).detail, diagnostic: nil)
            return
        }

        operationID += 1
        let id = operationID
        let source = originalText
        let target = QuizQuestionCount.target(for: source)
        quizTargetCount = target
        quizTask = Task { [weak self] in
            let result: Result<Quiz, Error>
            do {
                result = .success(try await handler(source, target))
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled else { return }
            self?.finishQuiz(result, id: id)
        }
    }

    private func finishQuiz(_ result: Result<Quiz, Error>, id: Int) {
        guard id == operationID, playbackMode == .generatingQuiz else { return }
        quizTask = nil

        switch result {
        case let .success(quiz):
            switch QuizQuestionCount.outcome(target: quizTargetCount, generated: quiz.questions.count) {
            case .insufficient:
                showQuizFailure(detail: localized("reader.error.quizInsufficient"), diagnostic: nil)
            case let .accept(count):
                quizSession = QuizSession(questions: Array(quiz.questions.prefix(count)))
                playbackMode = .quiz
                showQuizQuestion()
            }
        case let .failure(error):
            let failure = failureDetail(for: error)
            showQuizFailure(detail: failure.detail, diagnostic: failure.diagnostic)
        }
    }

    private func showQuizQuestion() {
        guard let quizSession, let question = quizSession.currentQuestion else { return }
        showsPausedIndicator = false
        quizContent = .question(question, number: quizSession.questionNumber, total: quizSession.questions.count)
        progressOverride = quizProgressText(quizSession)
        statusText = localized("reader.quiz.answerHint")
    }

    private func quizProgressText(_ session: QuizSession) -> String {
        String(format: localized("reader.quiz.progress"), session.questionNumber, session.questions.count)
    }

    private func answerQuiz(with choice: QuizChoice) {
        guard playbackMode == .quiz, var session = quizSession,
              let isCorrect = session.answer(choice),
              let question = session.currentQuestion,
              let selectedAnswer = session.selectedAnswer
        else { return }

        quizSession = session
        let finalScore: ReaderQuizContent.FinalScore?
        if session.isLastQuestion {
            finalScore = .init(correct: session.correctAnswerCount, total: session.questions.count)
            statusText = localized("reader.quiz.finishHint")
        } else {
            finalScore = nil
            statusText = localized("reader.quiz.nextHint")
        }
        quizContent = .feedback(question, selected: selectedAnswer, isCorrect: isCorrect, finalScore: finalScore)
        progressOverride = quizProgressText(session)
    }

    private func advanceQuiz() {
        guard var session = quizSession else { return }
        switch session.advance() {
        case .nextQuestion:
            quizSession = session
            showQuizQuestion()
        case .completed:
            quizSession = session
            let attempt = QuizAttempt(
                correctCount: session.correctAnswerCount,
                questionCount: session.questions.count
            )
            restoreAfterQuiz(status: "", resumePlayback: false)
            onQuizCompleted?(attempt)
        case .unanswered:
            return
        }
    }

    private func showQuizFailure(detail: String, diagnostic: String?) {
        playbackMode = .quizError
        quizFailureDetail = detail
        quizDiagnosticExcerpt = diagnostic
        isShowingQuizDiagnostic = false
        renderQuizFailure()
    }

    private func renderQuizFailure() {
        showsPausedIndicator = false
        quizContent = nil
        displayText = localized("reader.quiz.failed")
        let detail = quizFailureDetail ?? localized("reader.quiz.failedDefault")
        let hint = quizDiagnosticExcerpt == nil ? "" : localized("reader.quiz.diagnosticHint")
        statusText = String(format: localized("reader.quiz.failedStatus"), detail, hint)
        progressOverride = ""
    }

    func toggleQuizDiagnostic() {
        guard playbackMode == .quizError, let diagnostic = quizDiagnosticExcerpt else { return }
        isShowingQuizDiagnostic.toggle()
        guard isShowingQuizDiagnostic else {
            renderQuizFailure()
            return
        }

        showsPausedIndicator = false
        displayText = localized("reader.quiz.diagnosticTitle")
        quizContent = .diagnostic(diagnostic)
        statusText = localized("reader.quiz.diagnosticStatus")
        progressOverride = ""
    }

    private func restoreAfterQuiz(status: String, resumePlayback: Bool) {
        guard let returnState = quizReturnState else { return }
        quizReturnState = nil
        quizSession = nil
        quizTask = nil
        quizFailureDetail = nil
        quizDiagnosticExcerpt = nil
        isShowingQuizDiagnostic = false
        playbackMode = returnState.playbackMode
        currentIntervalElapsed = returnState.currentIntervalElapsed
        intervalStartedAt = nil
        cancelTimer()

        quizContent = nil
        let isFinished = playbackMode == .originalFinished || playbackMode == .summaryFinished
        let shouldResume = resumePlayback && !returnState.wasPaused && !isFinished
        isPaused = !shouldResume
        showsPausedIndicator = shouldResume ? false : !isFinished
        focusHighlightEnabled = true
        displayText = tokens[currentIndex]
        statusText = status
        progressOverride = nil

        if shouldResume { scheduleCurrentToken() }
    }

    // MARK: Errors

    private func failureDetail(for error: Error) -> (detail: String, diagnostic: String?) {
        if let aiError = error as? ReaderAIError {
            return (aiError.detail, aiError.diagnostic)
        }
        if let quizError = error as? QuizError {
            switch quizError {
            case .invalidResponse:
                return (localized("reader.error.quizFormat"), nil)
            case .tooManyQuestions:
                return (localized("reader.error.quizTooMany"), nil)
            }
        }
        return (localized("reader.error.generic"), nil)
    }
}
