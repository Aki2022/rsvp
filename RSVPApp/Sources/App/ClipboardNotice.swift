import AppKit
import SwiftUI

/// The four reasons the clipboard cannot be read, each with its own message.
enum ClipboardNotice: Equatable {
    case denied
    case alwaysDenied
    case emptyText
    case urlsOnly

    init?(_ result: ClipboardReadResult) {
        switch result {
        case .text: return nil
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
        case .urlsOnly: "notice.urlsOnly.title"
        }
    }

    var messageKey: LocalizedStringResource {
        switch self {
        case .denied: "notice.denied.message"
        case .alwaysDenied: "notice.alwaysDenied.message"
        case .emptyText: "notice.emptyText.message"
        case .urlsOnly: "notice.urlsOnly.message"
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
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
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

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}
