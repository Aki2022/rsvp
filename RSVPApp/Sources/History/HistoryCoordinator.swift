import AppKit
import Foundation
import Observation
import RSVPCore
import UniformTypeIdentifiers

/// A user-visible history failure. The message is shown in the History window.
enum HistoryFailure: Equatable, Sendable {
    case load
    case save
    case export
    case delete

    var message: String { message(in: .main) }

    func message(in bundle: Bundle = .main) -> String {
        switch self {
        case .load:
            return String(localized: "history.error.load", bundle: bundle)
        case .save:
            return String(localized: "history.error.save", bundle: bundle)
        case .export:
            return String(localized: "history.error.export", bundle: bundle)
        case .delete:
            return String(localized: "history.error.delete", bundle: bundle)
        }
    }
}

/// Owns the reading history shown in the History window and links each Reader session
/// to its quiz attempts. It only ever holds numbers: no source text, title or excerpt.
///
/// Parent integration (`AppState` / the window controller) calls:
/// - `beginSession(isOnboardingSample:)` when a Reader opens,
/// - `recordSessionCompletion(_:)` from `ReaderViewModel.onSessionCompleted`,
/// - `recordQuizAttempt(_:)` from `ReaderViewModel.onQuizCompleted`,
/// - `endSession()` when the Reader closes.
@MainActor
@Observable
final class HistoryCoordinator {
    /// Stored sessions, oldest first.
    private(set) var sessions: [ReadingSession] = []
    /// A failure to show, or `nil`.
    private(set) var lastErrorMessage: String?

    @ObservationIgnored private let store: ReadingHistoryStore
    @ObservationIgnored var bundleProvider: @MainActor () -> Bundle = { .main }
    /// Position in the store of the session the open Reader has saved, once its original text finished.
    private(set) var activeSessionIndex: Int?
    /// Quiz attempts taken before the original text finished. Saved only if it finishes.
    private(set) var pendingQuizAttempts: [QuizAttempt] = []
    /// Set by `beginSession`. An onboarding sample never reaches the store.
    private(set) var currentSessionIsOnboardingSample = false

    init(store: ReadingHistoryStore = ReadingHistoryStore()) {
        self.store = store
        refresh()
    }

    // MARK: Session lifecycle

    /// Starts tracking a new Reader session and discards anything left from the previous one.
    func beginSession(isOnboardingSample: Bool) {
        pendingQuizAttempts = []
        activeSessionIndex = nil
        currentSessionIsOnboardingSample = isOnboardingSample
    }

    /// Saves the finished original reading, with any quiz attempts taken before it finished.
    func recordSessionCompletion(_ result: ReaderSessionResult) {
        guard !result.isOnboardingSample else { return }

        var session = result.session
        session.quizAttempts.append(contentsOf: pendingQuizAttempts)
        do {
            activeSessionIndex = try store.append(session)
            pendingQuizAttempts = []
            try reload()
        } catch {
            report(.save)
        }
    }

    /// Attaches a quiz attempt to the saved session, or holds it until the original text finishes.
    func recordQuizAttempt(_ attempt: QuizAttempt) {
        guard !currentSessionIsOnboardingSample else { return }
        guard let index = activeSessionIndex else {
            pendingQuizAttempts.append(attempt)
            return
        }
        do {
            try store.appendQuizAttempt(attempt, toSessionAt: index)
            try reload()
        } catch {
            report(.save)
        }
    }

    /// Ends the Reader session. Quiz attempts not yet saved are discarded.
    func endSession() {
        activeSessionIndex = nil
        pendingQuizAttempts = []
        currentSessionIsOnboardingSample = false
    }

    // MARK: Actions

    /// Reloads the sessions from the store.
    func reload() throws {
        sessions = try store.load()
        lastErrorMessage = nil
    }

    /// Reloads for display. A failure is shown as `lastErrorMessage`, never thrown.
    func refresh() {
        do {
            try reload()
        } catch {
            report(.load)
        }
    }

    func exportCSV() throws -> String {
        try store.exportCSV()
    }

    /// Writes the CSV as UTF-8 to `url`.
    func writeCSV(to url: URL) throws {
        try exportCSV().write(to: url, atomically: true, encoding: .utf8)
    }

    /// Asks where to save, then writes the CSV there. Returns `true` only when a file was written.
    @discardableResult
    func exportCSVWithSavePanel() -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "rsvp-reading-history.csv"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            try writeCSV(to: url)
            return true
        } catch {
            report(.export)
            return false
        }
    }

    @ObservationIgnored var onDeleteAll: (() -> Void)?

    /// Removes every stored session. A Reader that is still open no longer attaches to a saved session.
    func deleteAll() throws {
        onDeleteAll?()
        try store.deleteAll()
        sessions = []
        activeSessionIndex = nil
        lastErrorMessage = nil
    }

    /// Shows `failure` in the History window.
    func report(_ failure: HistoryFailure) {
        lastErrorMessage = failure.message(in: bundleProvider())
    }
}
