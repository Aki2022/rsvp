import Foundation
import ServiceManagement

/// The login item states the Settings screen cares about, without the framework type.
enum LoginItemStatus: Equatable, Sendable {
    case enabled
    /// Registered, but the user still has to approve it in System Settings.
    case requiresApproval
    case notRegistered
    case notFound
}

/// What the Settings screen needs from the login item. Tests substitute a fake.
@MainActor
protocol LoginItemControlling: AnyObject {
    var isEnabled: Bool { get }
    var requiresApproval: Bool { get }
    /// Registers or unregisters the app as a login item. Errors are passed through unchanged.
    func setEnabled(_ enabled: Bool) throws
}

/// The part of `SMAppService` the manager uses. Production wraps `SMAppService.mainApp`.
@MainActor
protocol LoginItemService: AnyObject {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() throws
}

/// Production login item backed by `SMAppService.mainApp`.
@MainActor
final class MainAppLoginItemService: LoginItemService {
    var status: LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notRegistered: .notRegistered
        case .notFound: .notFound
        @unknown default: .notFound
        }
    }

    func register() throws {
        try SMAppService.mainApp.register()
    }

    func unregister() throws {
        try SMAppService.mainApp.unregister()
    }
}

/// Launch-at-login control. Reads the live status each time, so a change made in System Settings is seen.
@MainActor
final class LoginItemManager: LoginItemControlling {
    private let service: any LoginItemService

    init(service: any LoginItemService = MainAppLoginItemService()) {
        self.service = service
    }

    var isEnabled: Bool {
        service.status == .enabled
    }

    var requiresApproval: Bool {
        service.status == .requiresApproval
    }

    func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try service.register()
        } else {
            try service.unregister()
        }
    }
}
