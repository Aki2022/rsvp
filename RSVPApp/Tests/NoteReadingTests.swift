import AppKit
import Carbon.HIToolbox
import RSVPCore
import XCTest
@testable import RSVPClipboard

// Synthetic paths only. Never put a real user path or account name in these tests.

private struct FilePasteboard: PasteboardProviding {
    var accessBehavior: NSPasteboard.AccessBehavior = .default
    var types: [NSPasteboard.PasteboardType]?
    var values: [NSPasteboard.PasteboardType: String] = [:]

    func string(forType dataType: NSPasteboard.PasteboardType) -> String? { values[dataType] }
}

final class ClipboardFileReadTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/tmp/home-example", isDirectory: true)

    private func read(_ pasteboard: FilePasteboard) -> ClipboardReadResult {
        ClipboardReader(pasteboard: pasteboard, homeDirectory: home).read()
    }

    func testAbsolutePathTextIsAFileReference() {
        XCTAssertEqual(
            read(FilePasteboard(types: [.string], values: [.string: "/tmp/Notes/a.md"])),
            .fileReference(.file(URL(fileURLWithPath: "/tmp/Notes/a.md")))
        )
        XCTAssertEqual(
            read(FilePasteboard(types: [.string], values: [.string: "~/Notes/a.txt"])),
            .fileReference(.file(URL(fileURLWithPath: "/tmp/home-example/Notes/a.txt")))
        )
    }

    func testObsidianLinkIsAFileReferenceNotUrlsOnly() {
        XCTAssertEqual(
            read(FilePasteboard(types: [.string], values: [.string: "obsidian://open?vault=V&file=a"])),
            .fileReference(.obsidian(ObsidianLink(vault: "V", file: "a", path: nil)))
        )
    }

    func testFinderCopiedFileUsesTheFileURLNotTheNameText() {
        let pasteboard = FilePasteboard(
            types: [.fileURL, .string],
            values: [.fileURL: "file:///tmp/Notes/My%20note.md", .string: "My note.md"]
        )
        XCTAssertEqual(read(pasteboard), .fileReference(.file(URL(fileURLWithPath: "/tmp/Notes/My note.md"))))
    }

    func testOrdinaryTextIsUnchanged() {
        XCTAssertEqual(
            read(FilePasteboard(types: [.string], values: [.string: "メモ /tmp/a.md を見た"])),
            .text("メモ /tmp/a.md を見た")
        )
    }

    func testFileReferenceHasNoNotice() {
        XCTAssertNil(ClipboardNotice(.fileReference(.file(URL(fileURLWithPath: "/tmp/a.md")))))
        XCTAssertFalse(ClipboardNotice.noteLoading.offersSystemSettings)
        XCTAssertFalse(ClipboardNotice.noteFailed(.notFound).offersSystemSettings)
    }

    func testEveryNoteFailureHasItsOwnMessage() {
        let failures: [NoteLoadFailure] = [
            .notFound, .unsupportedType, .tooLarge(maximumBytes: 2 * 1024 * 1024), .notUTF8, .permissionDenied,
            .unreadable, .nothingReadable, .vaultConfigUnreadable, .vaultNotFound, .outsideVault,
            .missingTarget, .timedOut,
        ]
        let keys = Set(failures.map { ClipboardNotice.noteFailed($0).messageKey.key })
        XCTAssertEqual(keys.count, failures.count)
        let bundle = Bundle(for: AppState.self)
        for failure in failures {
            let key = ClipboardNotice.noteFailed(failure).messageKey.key
            for language in ["ja", "en"] {
                let path = try? XCTUnwrap(bundle.path(forResource: language, ofType: "lproj"))
                let localized = path.flatMap(Bundle.init(path:))?.localizedString(forKey: key, value: "MISSING", table: nil)
                XCTAssertNotEqual(localized, "MISSING", "\(key) has no \(language) text")
            }
        }
    }
}

private final class RecordingNoticePresenter: ClipboardNoticePresenting {
    var notices: [ClipboardNotice] = []
    var dismissCount = 0
    func show(_ notice: ClipboardNotice) { notices.append(notice) }
    func dismiss() { dismissCount += 1 }
}

private final class ReaderSpy: ReaderPresenting {
    var onClosed: (() -> Void)?
    func show() {}
    func bringToFront() {}
    func close() { onClosed?() }
}

/// A loader the test controls: returns a fixed result, optionally after the test releases it.
private final class StubNoteLoader: NoteLoading, @unchecked Sendable {
    let result: Result<String, NoteLoadFailure>
    let gate: DispatchSemaphore?
    private let lock = NSLock()
    private var _requests: [ClipboardFileReference] = []
    var requests: [ClipboardFileReference] { lock.withLock { _requests } }

    init(_ result: Result<String, NoteLoadFailure>, gate: DispatchSemaphore? = nil) {
        self.result = result
        self.gate = gate
    }

    func load(_ reference: ClipboardFileReference) -> Result<String, NoteLoadFailure> {
        lock.withLock { _requests.append(reference) }
        gate?.wait()
        return result
    }
}

@MainActor
final class NoteReadingAppStateTests: XCTestCase {
    private struct Harness {
        let state: AppState
        let notices: RecordingNoticePresenter
    }

    private func makeHarness(
        clipboard: String? = nil,
        loader: any NoteLoading,
        timing: NoteLoadTiming = NoteLoadTiming(loadingNoticeDelay: .seconds(30), timeout: .seconds(30)),
        picker: @escaping @MainActor () -> URL? = { nil }
    ) -> Harness {
        let suiteName = "com.rsvpclipboard.tests.notes.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rsvp-notes-test-\(UUID().uuidString)", isDirectory: true)
        let notices = RecordingNoticePresenter()
        let pasteboard = FilePasteboard(types: clipboard == nil ? nil : [.string], values: clipboard.map { [.string: $0] } ?? [:])
        let state = AppState(
            hotkeyManager: GlobalHotkeyManager(
                keyCode: 111,
                carbonModifiers: UInt32(controlKey | optionKey | cmdKey | shiftKey),
                signature: 0x5453_5433,
                hotKeyIdentifier: 4
            ),
            clipboardReader: ClipboardReader(pasteboard: pasteboard),
            chunker: WhitespaceChunker(),
            settingsStore: SettingsStore(defaults: defaults),
            historyCoordinator: HistoryCoordinator(store: ReadingHistoryStore(fileURL: tempDir.appendingPathComponent("history.json"))),
            promptStore: PromptStore(baseDirectory: tempDir),
            noteLoader: loader,
            noteLoadTiming: timing,
            noteFilePicker: picker,
            presenterFactory: { _, onClosed in
                let spy = ReaderSpy()
                spy.onClosed = onClosed
                return spy
            },
            noticePresenter: notices
        )
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        return Harness(state: state, notices: notices)
    }

    func testClipboardPathOpensTheCleanedNoteText() async throws {
        let loader = StubNoteLoader(.success("note body text"))
        let harness = makeHarness(clipboard: "/tmp/Notes/a.md", loader: loader)

        harness.state.readClipboard()
        await harness.state.noteLoadTask?.value

        XCTAssertEqual(loader.requests, [.file(URL(fileURLWithPath: "/tmp/Notes/a.md"))])
        let viewModel = try XCTUnwrap(harness.state.readerViewModel)
        XCTAssertEqual(viewModel.originalText, "note body text")
        XCTAssertFalse(viewModel.isOnboardingSample)
        XCTAssertTrue(harness.notices.notices.isEmpty)
    }

    func testOpenFileMenuReadsThePickedFile() async throws {
        let picked = URL(fileURLWithPath: "/tmp/Notes/picked.txt")
        let loader = StubNoteLoader(.success("picked text"))
        let harness = makeHarness(loader: loader, picker: { picked })

        harness.state.openNoteFile()
        await harness.state.noteLoadTask?.value

        XCTAssertEqual(loader.requests, [.file(picked)])
        XCTAssertEqual(harness.state.readerViewModel?.originalText, "picked text")
    }

    func testOpenFileUsesACopiedPathWithoutThePicker() async throws {
        let loader = StubNoteLoader(.success("copied path text"))
        var pickerCalls = 0
        let harness = makeHarness(clipboard: "/tmp/Notes/copied.md", loader: loader, picker: {
            pickerCalls += 1
            return URL(fileURLWithPath: "/tmp/Notes/picked.txt")
        })

        harness.state.openNoteFile()
        await harness.state.noteLoadTask?.value

        XCTAssertEqual(pickerCalls, 0)
        XCTAssertEqual(loader.requests, [.file(URL(fileURLWithPath: "/tmp/Notes/copied.md"))])
        XCTAssertEqual(harness.state.readerViewModel?.originalText, "copied path text")
    }

    func testOpenFileUsesACopiedObsidianLinkWithoutThePicker() async {
        let loader = StubNoteLoader(.success("vault text"))
        var pickerCalls = 0
        let harness = makeHarness(clipboard: "obsidian://open?vault=V&file=a", loader: loader, picker: {
            pickerCalls += 1
            return nil
        })

        harness.state.openNoteFile()
        await harness.state.noteLoadTask?.value

        XCTAssertEqual(pickerCalls, 0)
        XCTAssertEqual(loader.requests, [.obsidian(ObsidianLink(vault: "V", file: "a", path: nil))])
    }

    func testOpenFileFallsBackToThePickerWhenTheClipboardIsNotAPath() async {
        let picked = URL(fileURLWithPath: "/tmp/Notes/picked.txt")
        let loader = StubNoteLoader(.success("picked text"))
        let harness = makeHarness(clipboard: "ただの文章です", loader: loader, picker: { picked })

        harness.state.openNoteFile()
        await harness.state.noteLoadTask?.value

        XCTAssertEqual(loader.requests, [.file(picked)])
    }

    func testReadLinkReadsTheClipboardLikeTheShortcut() async throws {
        let loader = StubNoteLoader(.success("linked note text"))
        let harness = makeHarness(clipboard: "/tmp/Notes/linked.md", loader: loader)

        XCTAssertTrue(harness.state.handleOpenURL(URL(string: "rsvp-clipboard://read")!))
        await harness.state.noteLoadTask?.value

        XCTAssertEqual(loader.requests, [.file(URL(fileURLWithPath: "/tmp/Notes/linked.md"))])
        XCTAssertEqual(harness.state.readerViewModel?.originalText, "linked note text")
    }

    func testReadLinkReadsPlainClipboardText() {
        let harness = makeHarness(clipboard: "Plain words to read from the link.", loader: StubNoteLoader(.success("unused")))

        XCTAssertTrue(harness.state.handleOpenURL(URL(string: "rsvp-clipboard://read")!))

        XCTAssertEqual(harness.state.readerViewModel?.originalText, "Plain words to read from the link.")
    }

    func testUnknownLinkDoesNothing() {
        let harness = makeHarness(clipboard: "Plain words.", loader: StubNoteLoader(.success("unused")))

        XCTAssertFalse(harness.state.handleOpenURL(URL(string: "rsvp-clipboard://summary")!))

        XCTAssertNil(harness.state.readerViewModel)
    }

    func testCancelledPickerDoesNothing() {
        let loader = StubNoteLoader(.success("unused"))
        let harness = makeHarness(loader: loader, picker: { nil })

        harness.state.openNoteFile()

        XCTAssertNil(harness.state.noteLoadTask)
        XCTAssertTrue(loader.requests.isEmpty)
        XCTAssertNil(harness.state.readerViewModel)
    }

    func testFailureShowsItsNoticeAndNoReader() async {
        let harness = makeHarness(clipboard: "obsidian://open?vault=V&file=a", loader: StubNoteLoader(.failure(.vaultNotFound)))

        harness.state.readClipboard()
        await harness.state.noteLoadTask?.value

        XCTAssertEqual(harness.notices.notices, [.noteFailed(.vaultNotFound)])
        XCTAssertNil(harness.state.readerViewModel)
    }

    func testSlowLoadShowsLoadingThenDismissesItOnSuccess() async throws {
        let gate = DispatchSemaphore(value: 0)
        let loader = StubNoteLoader(.success("slow body"), gate: gate)
        let harness = makeHarness(
            clipboard: "/tmp/Notes/slow.md",
            loader: loader,
            timing: NoteLoadTiming(loadingNoticeDelay: .milliseconds(10), timeout: .seconds(30))
        )

        harness.state.readClipboard()
        try await waitUntil { harness.notices.notices == [.noteLoading] }
        gate.signal()
        await harness.state.noteLoadTask?.value

        XCTAssertEqual(harness.notices.notices, [.noteLoading])
        XCTAssertEqual(harness.notices.dismissCount, 1)
        XCTAssertEqual(harness.state.readerViewModel?.originalText, "slow body")
    }

    func testLoadThatNeverFinishesTimesOut() async {
        let gate = DispatchSemaphore(value: 0)
        let loader = StubNoteLoader(.success("too late"), gate: gate)
        let harness = makeHarness(
            clipboard: "/tmp/Notes/stuck.md",
            loader: loader,
            timing: NoteLoadTiming(loadingNoticeDelay: .seconds(30), timeout: .milliseconds(50))
        )

        // Without a working timeout the read would block forever; release it after a while so a
        // broken timeout fails this test (a late success opens a Reader) instead of hanging it.
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { gate.signal() }
        harness.state.readClipboard()
        await harness.state.noteLoadTask?.value

        XCTAssertEqual(harness.notices.notices, [.noteFailed(.timedOut)])
        XCTAssertNil(harness.state.readerViewModel)
    }

    func testOpenReaderIsBroughtForwardInsteadOfLoading() async throws {
        let loader = StubNoteLoader(.success("first"))
        let harness = makeHarness(clipboard: "/tmp/Notes/a.md", loader: loader, picker: { URL(fileURLWithPath: "/tmp/b.md") })
        harness.state.readClipboard()
        await harness.state.noteLoadTask?.value
        let first = try XCTUnwrap(harness.state.readerViewModel)

        harness.state.openNoteFile()
        harness.state.readClipboard()

        XCTAssertEqual(loader.requests.count, 1)
        XCTAssertTrue(harness.state.readerViewModel === first)
    }

    func testStandardTimingMatchesTheSpec() {
        XCTAssertEqual(NoteLoadTiming.standard.timeout, .seconds(20))
        XCTAssertEqual(NoteFileLoader.defaultMaximumBytes, 2 * 1024 * 1024)
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("condition not met in time")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

final class AppDataLocationObsidianTests: XCTestCase {
    func testObsidianConfigFollowsTheOverride() {
        XCTAssertEqual(
            AppDataLocation.resolve(environment: [:], honorsOverride: true).obsidianConfigURL,
            NoteReferenceLoader.defaultObsidianConfigURL
        )
        let root = "/private/tmp/rsvp-ui-smoke-test-root"
        XCTAssertEqual(
            AppDataLocation.resolve(environment: ["RSVP_DATA_ROOT": root], honorsOverride: true).obsidianConfigURL.path,
            root + "/obsidian.json"
        )
    }
}

@MainActor
final class AppURLCommandTests: XCTestCase {
    func testReadLinkIsTheReadCommand() {
        XCTAssertEqual(AppURLCommand(url: URL(string: "rsvp-clipboard://read")!), .readClipboard)
        XCTAssertEqual(AppURLCommand(url: URL(string: "RSVP-Clipboard://READ/")!), .readClipboard)
    }

    func testOtherLinksAreIgnored() {
        XCTAssertNil(AppURLCommand(url: URL(string: "rsvp-clipboard://summary")!))
        XCTAssertNil(AppURLCommand(url: URL(string: "rsvp-clipboard://")!))
        XCTAssertNil(AppURLCommand(url: URL(string: "https://read")!))
        XCTAssertNil(AppURLCommand(url: URL(string: "obsidian://read")!))
    }
}
