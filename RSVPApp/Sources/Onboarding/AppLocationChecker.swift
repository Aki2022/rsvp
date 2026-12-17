import AppKit
import Foundation

/// Where the app bundle is running from.
enum AppInstallLocation: Equatable, Sendable {
    /// `/Applications` or `~/Applications`. Login items and clipboard "Always Allow" work here.
    case inApplications
    /// Gatekeeper runs a quarantined app from a randomized read-only copy under `AppTranslocation`.
    case appTranslocated
    /// Anywhere else, such as Downloads, Desktop or a DerivedData build folder.
    case outsideApplications
}

/// Classifies the running bundle's path. Pure string logic apart from resolving the bundle URL,
/// so the tests can pass paths directly.
enum AppLocationChecker {
    /// The location of `bundle`, with symlinks resolved first.
    static func currentLocation(bundle: Bundle = .main, homeDirectory: String = NSHomeDirectory()) -> AppInstallLocation {
        let path = bundle.bundleURL.resolvingSymlinksInPath().path
        return classify(bundlePath: path, homeDirectory: homeDirectory)
    }

    /// Classifies a bundle path. The path is standardized first, so `..` components cannot hide a location.
    static func classify(bundlePath: String, homeDirectory: String) -> AppInstallLocation {
        let path = (bundlePath as NSString).standardizingPath
        if path.contains("/AppTranslocation/") {
            return .appTranslocated
        }
        let userApplications = ((homeDirectory as NSString).standardizingPath as NSString)
            .appendingPathComponent("Applications")
        let roots = ["/Applications", userApplications]
        if roots.contains(where: { isInside(path, root: $0) }) {
            return .inApplications
        }
        return .outsideApplications
    }

    /// Opens a Finder window on `/Applications`, so the user can drag the app there.
    @MainActor
    static func openApplicationsFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: "/Applications")])
    }

    /// Component-aware: `/ApplicationsOld` is not inside `/Applications`.
    private static func isInside(_ path: String, root: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
    }
}
