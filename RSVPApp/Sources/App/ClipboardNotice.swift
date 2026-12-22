import AppKit
import RSVPCore
import SwiftUI

/// Why nothing could be read yet, each with its own message: the clipboard's four
/// reasons, a note file that is still being fetched, and why a note file failed.
enum ClipboardNotice: Equatable {
    case denied
    case alwaysDenied
    case emptyText
    case protected
    case urlsOnly
    /// A note file is taking long to read (typically a cloud file being downloaded).
    case noteLoading
    case noteFailed(NoteLoadFailure)

    init?(_ result: ClipboardReadResult) {
        switch result {
        case .text, .fileReference: return nil
        case .denied: self = .denied
        case .alwaysDenied: self = .alwaysDenied
        case .emptyText: self = .emptyText
        case .urlsOnly: self = .urlsOnly
        }
    }

    var titleKey: LocalizedStringResource {
        switch self {
        case .denied: "notice.denied.title"
        case .alwaysDenied: "notice.alwaysDenied.title"
        case .emptyText: "notice.emptyText.title"
        case .protected: "notice.protected.title"
        case .urlsOnly: "notice.urlsOnly.title"
        case .noteLoading: "notice.note.loading.title"
        case .noteFailed: "notice.note.failed.title"
        }
    }

    var messageKey: LocalizedStringResource {
        switch self {
        case .denied: "notice.denied.message"
        case .alwaysDenied: "notice.alwaysDenied.message"
        case .emptyText: "notice.emptyText.message"
        case .protected: "notice.protected.message"
        case .urlsOnly: "notice.urlsOnly.message"
        case .noteLoading: "notice.note.loading.message"
        case let .noteFailed(failure): Self.messageKey(for: failure)
        }
    }

    private static func messageKey(for failure: NoteLoadFailure) -> LocalizedStringResource {
        switch failure {
        case .notFound: "notice.note.notFound.message"
        case .unsupportedType: "notice.note.unsupportedType.message"
        case let .tooLarge(maximumBytes): "notice.note.tooLarge.message \(maximumBytes / (1024 * 1024))"
        case .notUTF8: "notice.note.notUTF8.message"
        case .permissionDenied: "notice.note.permissionDenied.message"
        case .unreadable: "notice.note.unreadable.message"
        case .nothingReadable: "notice.note.nothingReadable.message"
        case .vaultConfigUnreadable: "notice.note.vaultConfigUnreadable.message"
        case .vaultNotFound: "notice.note.vaultNotFound.message"
        case .outsideVault: "notice.note.outsideVault.message"
        case .missingTarget: "notice.note.missingTarget.message"
        case .timedOut: "notice.note.timedOut.message"
        }
    }

    /// Only access problems can be fixed in System Settings.
    var offersSystemSettings: Bool {
        self == .denied || self == .alwaysDenied
    }
}

@MainActor
protocol ClipboardNoticePresenting: AnyObject {
    func show(_ notice: ClipboardNotice)
    /// Closes the notice window, if one is open.
    func dismiss()
}

extension ClipboardNoticePresenting {
    func dismiss() {}
}

struct ClipboardNoticeView: View {
    let notice: ClipboardNotice
    let openSettings: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text(notice.titleKey)
                    .font(.headline)
            } icon: {
                if notice == .noteLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            Text(notice.messageKey)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                if notice.offersSystemSettings {
                    Button("notice.openSettings", action: openSettings)
                }
                Button("notice.close", action: dismiss)
                    .keyboardShortcut(.cancelAction)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

/// A small, non-modal window that explains why nothing could be read.
@MainActor
final class ClipboardNoticeWindowController: NSObject, ClipboardNoticePresenting, NSWindowDelegate {
    private var window: NSWindow?
    var localeProvider: @MainActor () -> Locale = { .current }

    func show(_ notice: ClipboardNotice) {
        let view = ClipboardNoticeView(
            notice: notice,
            openSettings: { [weak self] in
                openClipboardPrivacySettings()
                self?.window?.close()
            },
            dismiss: { [weak self] in self?.window?.close() }
        )
        let localizedView = view.environment(\.locale, localeProvider())

        if let window, let hosting = window.contentViewController as? NSHostingController<AnyView> {
            hosting.rootView = AnyView(localizedView)
        } else {
            let created = NSWindow(contentViewController: NSHostingController(rootView: AnyView(localizedView)))
            created.styleMask = [.titled, .closable]
            created.title = "RSVP Clipboard"
            created.isReleasedWhenClosed = false
            created.hidesOnDeactivate = false
            created.delegate = self
            created.center()
            window = created
        }

        AppActivation.bringToFront()
        window?.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}
