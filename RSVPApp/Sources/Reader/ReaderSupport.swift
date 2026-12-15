import AppKit
import Foundation
import RSVPCore

/// Splits text into reading chunks. `BudouXChunker` conforms by default;
/// tests can inject a lightweight stub.
protocol ReaderChunking: Sendable {
    func chunks(for source: String) -> [String]
}

extension BudouXChunker: ReaderChunking {}

enum ReaderTheme: String, CaseIterable, Equatable, Sendable {
    case system
    case dark
    case light
}

struct ReaderAppearance: Equatable, Sendable {
    static let defaultMaximumFontSize: CGFloat = 128
    static let minimumFontSize: CGFloat = 24

    var theme: ReaderTheme = .dark
    /// Upper bound for the centered chunk; it still shrinks to fit the window.
    var maximumFontSize: CGFloat = ReaderAppearance.defaultMaximumFontSize
}

/// The three AI actions the Reader can request. A provider attaches them
/// (`AppState.aiHooks`); with none attached the Reader reports the action as unavailable.
struct ReaderAIHooks: Sendable {
    /// Source text → summary text.
    var summary: (@Sendable (String) async throws -> String)?
    /// Source text and the target question count → quiz.
    var quiz: (@Sendable (String, Int) async throws -> Quiz)?
    /// Source text → a complete, already validated HTML document.
    var diagram: (@Sendable (String) async throws -> String)?

    static let none = ReaderAIHooks()
}

/// Failure of an AI action, in words the Reader can show. `diagnostic` is shown with `d`.
struct ReaderAIError: Error, Equatable, Sendable {
    var detail: String
    var diagnostic: String?

    static var unavailable: ReaderAIError {
        unavailable(in: .main)
    }

    static func unavailable(in bundle: Bundle) -> ReaderAIError {
        ReaderAIError(detail: String(localized: "reader.error.unavailable", bundle: bundle), diagnostic: nil)
    }
}

/// A finished first reading of the original text, for the history layer.
struct ReaderSessionResult: Equatable, Sendable {
    let session: ReadingSession
    /// The built-in onboarding sample must not be recorded as a real reading.
    let isOnboardingSample: Bool
}

// MARK: - Clock

@MainActor
protocol ReaderTimerHandle: AnyObject {
    func cancel()
}

/// Time source and one-shot scheduler of the Reader, replaceable in tests.
@MainActor
protocol ReaderClock: AnyObject {
    var now: Date { get }
    func schedule(after interval: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any ReaderTimerHandle
}

@MainActor
final class SystemReaderClock: ReaderClock {
    private final class Handle: ReaderTimerHandle {
        private let timer: Timer
        init(_ timer: Timer) { self.timer = timer }
        func cancel() { timer.invalidate() }
    }

    var now: Date { Date() }

    func schedule(after interval: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any ReaderTimerHandle {
        let timer = Timer(timeInterval: max(0.001, interval), repeats: false) { _ in
            MainActor.assumeIsolated { action() }
        }
        RunLoop.main.add(timer, forMode: .common)
        return Handle(timer)
    }
}

// MARK: - Layout helpers

enum ReaderLayout {
    /// Index (in Characters) of the orange focal character: 30% into the chunk.
    static func focusIndex(forCount count: Int) -> Int? {
        guard count > 0 else { return nil }
        return min(count - 1, Int(Double(count) * 0.3))
    }

    /// Largest font size (≤ `maximum`, ≥ `minimum`) at which `token` fits `available`.
    /// Mirrors the legacy view: shrink by 2 pt until the wrapped height fits.
    @MainActor
    static func fittingFontSize(
        for token: String,
        available: CGSize,
        maximum: CGFloat,
        minimum: CGFloat = ReaderAppearance.minimumFontSize
    ) -> CGFloat {
        guard !token.isEmpty, available.width > 0, available.height > 0 else { return maximum }

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byCharWrapping

        func height(at size: CGFloat) -> CGFloat {
            NSAttributedString(
                string: token,
                attributes: [
                    .font: NSFont.systemFont(ofSize: size, weight: .bold),
                    .paragraphStyle: paragraph,
                ]
            )
            .boundingRect(with: available, options: [.usesLineFragmentOrigin, .usesFontLeading])
            .height
        }

        var size = maximum
        while height(at: size) > available.height, size > minimum {
            size -= 2
        }
        return max(size, minimum)
    }

    /// Content size of the Reader window on a screen: up to 960 × 460, inside the visible frame.
    static func windowSize(in visibleFrame: CGRect) -> CGSize {
        CGSize(
            width: min(960, max(1, visibleFrame.width - 32)),
            height: min(460, max(1, visibleFrame.height - 48))
        )
    }
}
