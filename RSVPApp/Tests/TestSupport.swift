import AppKit
import Foundation
import RSVPCore
import XCTest
@testable import RSVPClipboard

/// Deterministic time: nothing fires until `advance(by:)`.
@MainActor
final class ManualClock: ReaderClock {
    private final class Entry: ReaderTimerHandle {
        let fireAt: Date
        let action: @MainActor () -> Void
        var cancelled = false
        init(fireAt: Date, action: @escaping @MainActor () -> Void) {
            self.fireAt = fireAt
            self.action = action
        }
        func cancel() { cancelled = true }
    }

    private(set) var now = Date(timeIntervalSinceReferenceDate: 1_000)
    private var entries: [Entry] = []

    var pendingTimerCount: Int { entries.filter { !$0.cancelled }.count }

    func schedule(after interval: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any ReaderTimerHandle {
        let entry = Entry(fireAt: now.addingTimeInterval(max(0.001, interval)), action: action)
        entries.append(entry)
        return entry
    }

    func advance(by interval: TimeInterval) {
        let target = now.addingTimeInterval(interval)
        while let next = entries.filter({ !$0.cancelled && $0.fireAt <= target }).min(by: { $0.fireAt < $1.fireAt }) {
            now = next.fireAt
            entries.removeAll { $0 === next }
            next.cancelled = true
            next.action()
        }
        now = target
        entries.removeAll { $0.cancelled }
    }
}

/// Chunker that returns fixed chunks regardless of input.
struct FixedChunker: ReaderChunking {
    var chunks: [String]
    func chunks(for source: String) -> [String] { chunks }
}

/// Chunker whose output depends on the text, to tell the source from a summary.
struct ClosureChunker: ReaderChunking {
    var body: @Sendable (String) -> [String]
    func chunks(for source: String) -> [String] { body(source) }
}

/// Splits on whitespace, so summaries and sources map to predictable chunks.
struct WhitespaceChunker: ReaderChunking {
    func chunks(for source: String) -> [String] {
        TextCleaner.removingURLs(from: source).split(whereSeparator: \.isWhitespace).map(String.init)
    }
}

@MainActor
func makeViewModel(
    chunks: [String],
    wordsPerMinute: Int = 300,
    clock: ManualClock = ManualClock(),
    isOnboardingSample: Bool = false,
    source: String = "元の文章です。"
) -> (ReaderViewModel, ManualClock) {
    let viewModel = ReaderViewModel(
        sourceText: source,
        chunker: FixedChunker(chunks: chunks),
        wordsPerMinute: wordsPerMinute,
        isOnboardingSample: isOnboardingSample,
        clock: clock,
        diagramStoreFactory: { try DiagramTempStore() }
    )!
    return (viewModel, clock)
}

/// Waits (up to `timeout`) for main-actor state changed by an async task.
@MainActor
func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return condition()
}

let sampleQuiz: Quiz = {
    func question(_ index: Int, correct: QuizChoice) -> QuizQuestion {
        QuizQuestion(
            question: "問題\(index)",
            choices: QuizChoices(a: "選択肢A\(index)", b: "選択肢B\(index)", c: "選択肢C\(index)"),
            correctAnswer: correct,
            explanation: "解説\(index)"
        )
    }
    return Quiz(questions: [question(1, correct: .a), question(2, correct: .b), question(3, correct: .c)])
}()

/// Lets a `@Sendable` hook record a value for the test to read afterwards.
final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); defer { lock.unlock() }; stored = newValue }
    }
}
