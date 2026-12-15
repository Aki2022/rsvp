import AppKit
import Foundation
import Observation
import os
import RSVPCore

/// Owns the hotkey, the clipboard reader and the (single) Reader window.
@MainActor
@Observable
final class AppState {
    typealias ReaderPresenterFactory = (ReaderViewModel, @escaping () -> Void) -> any ReaderPresenting

    let hotkeyManager: GlobalHotkeyManager
    private(set) var clipboardNotice: ClipboardNotice?
    /// The open Reader session, if any.
    private(set) var readerViewModel: ReaderViewModel?

    /// AI actions applied to every Reader that opens from now on (set by the provider layer).
    @ObservationIgnored var aiHooks: ReaderAIHooks = .none
    /// Forwarded to every Reader; the history layer records the finished session.
    @ObservationIgnored var onSessionCompleted: ((ReaderSessionResult) -> Void)?
    @ObservationIgnored var onQuizCompleted: ((QuizAttempt) -> Void)?
    @ObservationIgnored var appearance = ReaderAppearance()
    @ObservationIgnored var wordsPerMinute = ReadingTiming.defaultWordsPerMinute

    @ObservationIgnored private let clipboardReader: ClipboardReader
    @ObservationIgnored private let chunker: any ReaderChunking
    @ObservationIgnored private let presenterFactory: ReaderPresenterFactory
    @ObservationIgnored private let noticePresenter: any ClipboardNoticePresenting
    @ObservationIgnored private var readerPresenter: (any ReaderPresenting)?

    init(
        hotkeyManager: GlobalHotkeyManager = GlobalHotkeyManager(),
        clipboardReader: ClipboardReader = ClipboardReader(),
        chunker: (any ReaderChunking)? = nil,
        presenterFactory: @escaping ReaderPresenterFactory = { viewModel, onClosed in
            ReaderWindowController(viewModel: viewModel, onClosed: onClosed)
        },
        noticePresenter: any ClipboardNoticePresenting = ClipboardNoticeWindowController()
    ) {
        self.hotkeyManager = hotkeyManager
        self.clipboardReader = clipboardReader
        self.chunker = chunker ?? Self.defaultChunker()
        self.presenterFactory = presenterFactory
        self.noticePresenter = noticePresenter
        hotkeyManager.onHotKeyPressed = { [weak self] in self?.readClipboard() }
    }

    var isReaderOpen: Bool { readerPresenter != nil }

    /// Registers the global shortcut. A failure is shown in the menu, never fatal.
    func start() {
        hotkeyManager.register()
    }

    /// The menu item and the hotkey both end up here.
    func readClipboard() {
        // An open Reader keeps its session: only bring it forward. The clipboard is
        // not even read, so no access prompt appears for a request that changes nothing.
        if let readerPresenter {
            readerPresenter.bringToFront()
            return
        }

        let result = clipboardReader.read()
        guard case let .text(text) = result else {
            if let notice = ClipboardNotice(result) {
                clipboardNotice = notice
                noticePresenter.show(notice)
            }
            return
        }

        clipboardNotice = nil
        openReader(for: text)
    }

    /// Opens a Reader for `text`. Returns the view model, or `nil` when nothing readable remains.
    @discardableResult
    func openReader(for text: String, isOnboardingSample: Bool = false) -> ReaderViewModel? {
        if let readerPresenter {
            readerPresenter.bringToFront()
            return readerViewModel
        }

        guard let viewModel = ReaderViewModel(
            sourceText: text,
            chunker: chunker,
            wordsPerMinute: wordsPerMinute,
            isOnboardingSample: isOnboardingSample,
            appearance: appearance
        ) else {
            clipboardNotice = .urlsOnly
            noticePresenter.show(.urlsOnly)
            return nil
        }

        viewModel.aiHooks = aiHooks
        viewModel.onSessionCompleted = { [weak self] result in self?.onSessionCompleted?(result) }
        viewModel.onQuizCompleted = { [weak self] attempt in self?.onQuizCompleted?(attempt) }

        let presenter = presenterFactory(viewModel) { [weak self] in
            self?.readerDidClose(viewModel)
        }
        readerViewModel = viewModel
        readerPresenter = presenter
        presenter.show()
        return viewModel
    }

    private func readerDidClose(_ viewModel: ReaderViewModel) {
        guard readerViewModel === viewModel else { return }
        readerViewModel = nil
        // Release the controller after the window finished closing.
        let presenter = readerPresenter
        readerPresenter = nil
        DispatchQueue.main.async { _ = presenter }
    }

    private static func defaultChunker() -> any ReaderChunking {
        do {
            return try BudouXChunker()
        } catch {
            Logger(subsystem: "com.rsvpclipboard.app", category: "chunking")
                .error("BudouX model unavailable, falling back to whitespace splitting: \(String(describing: error), privacy: .public)")
            return FallbackWhitespaceChunker()
        }
    }
}

private struct FallbackWhitespaceChunker: ReaderChunking {
    func chunks(for source: String) -> [String] {
        TextCleaner.removingURLs(from: source)
            .split(whereSeparator: \.isWhitespace)
            .flatMap { piece -> [String] in
                let chars = Array(piece)
                guard chars.count > BudouXChunker.maximumChunkLength else { return [String(piece)] }
                return stride(from: 0, to: chars.count, by: BudouXChunker.maximumChunkLength).map { start in
                    String(chars[start..<min(start + BudouXChunker.maximumChunkLength, chars.count)])
                }
            }
    }
}
