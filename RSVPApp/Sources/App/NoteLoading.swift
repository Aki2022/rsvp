import AppKit
import Foundation
import RSVPCore
import UniformTypeIdentifiers

/// Loads a note file reference into readable text. Called off the main thread.
protocol NoteLoading: Sendable {
    func load(_ reference: ClipboardFileReference) -> Result<String, NoteLoadFailure>
}

extension NoteReferenceLoader: NoteLoading {}

struct NoteLoadTiming: Equatable, Sendable {
    /// How long a load may run before "fetching" is shown.
    var loadingNoticeDelay: Duration
    /// When to give up (a cloud file that never arrives).
    var timeout: Duration

    static let standard = NoteLoadTiming(loadingNoticeDelay: .milliseconds(500), timeout: .seconds(20))
}

/// Races a blocking file read against a timeout. The read cannot be interrupted, so on timeout
/// it keeps running in the background and its late result is dropped.
enum NoteLoadRace {
    static func load(
        _ reference: ClipboardFileReference,
        with loader: any NoteLoading,
        timeout: Duration
    ) async -> Result<String, NoteLoadFailure> {
        await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            Task.detached(priority: .userInitiated) {
                once.resume(loader.load(reference))
            }
            Task.detached {
                try? await Task.sleep(for: timeout)
                once.resume(.failure(.timedOut))
            }
        }
    }

    private final class ResumeOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Result<String, NoteLoadFailure>, Never>?

        init(_ continuation: CheckedContinuation<Result<String, NoteLoadFailure>, Never>) {
            self.continuation = continuation
        }

        func resume(_ result: Result<String, NoteLoadFailure>) {
            let pending: CheckedContinuation<Result<String, NoteLoadFailure>, Never>? = lock.withLock {
                defer { continuation = nil }
                return continuation
            }
            pending?.resume(returning: result)
        }
    }
}

/// The "Open File…" panel, limited to the note types the app reads.
@MainActor
enum NoteFilePicker {
    static let allowedExtensions = ["md", "txt"]

    static func choose() -> URL? {
        AppActivation.bringToFront()
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = allowedExtensions.compactMap { UTType(filenameExtension: $0) }
        return panel.runModal() == .OK ? panel.url : nil
    }
}
