import Carbon
import Foundation
import Observation

/// Outcome of the last `RegisterEventHotKey` call.
enum HotkeyRegistrationStatus: Equatable {
    case registered
    /// The raw `OSStatus` (for example `eventHotKeyExistsErr` when another app owns the shortcut).
    case failed(OSStatus)
}

/// System-wide shortcut built on Carbon `RegisterEventHotKey`.
///
/// Carbon hot keys need no Accessibility or Input Monitoring permission and work
/// regardless of the active input source because they match physical key codes.
@MainActor
@Observable
final class GlobalHotkeyManager {
    /// Virtual key code of the physical R key (ANSI layout position, also R on JIS).
    static let defaultKeyCode: UInt32 = 15
    /// Control + Option.
    static let defaultCarbonModifiers: UInt32 = UInt32(controlKey | optionKey)
    /// FourCharCode `RSVP`.
    static let defaultSignature: FourCharCode = 0x5253_5650
    static let defaultHotKeyIdentifier: UInt32 = 1

    private(set) var keyCode: UInt32
    private(set) var carbonModifiers: UInt32
    let signature: FourCharCode
    let hotKeyIdentifier: UInt32

    /// `nil` until `register()` has been called (or after `unregister()`).
    private(set) var registrationStatus: HotkeyRegistrationStatus?

    /// Called on the main actor each time the registered shortcut is pressed.
    @ObservationIgnored var onHotKeyPressed: (() -> Void)?

    @ObservationIgnored private var hotKeyReference: EventHotKeyRef?
    @ObservationIgnored private var eventHandlerReference: EventHandlerRef?

    init(
        keyCode: UInt32 = GlobalHotkeyManager.defaultKeyCode,
        carbonModifiers: UInt32 = GlobalHotkeyManager.defaultCarbonModifiers,
        signature: FourCharCode = GlobalHotkeyManager.defaultSignature,
        hotKeyIdentifier: UInt32 = GlobalHotkeyManager.defaultHotKeyIdentifier
    ) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.signature = signature
        self.hotKeyIdentifier = hotKeyIdentifier
    }

    isolated deinit {
        unregister()
        removeEventHandler()
    }

    var isRegistered: Bool { registrationStatus == .registered }

    /// Registers the shortcut, replacing any earlier registration of this manager.
    /// The result is published in `registrationStatus`; a failure never throws so the
    /// menu bar command keeps working when the shortcut is taken.
    func register() {
        releaseHotKey()
        guard installEventHandlerIfNeeded() else { return }

        let identifier = EventHotKeyID(signature: signature, id: hotKeyIdentifier)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            carbonModifiers,
            identifier,
            GetApplicationEventTarget(),
            OptionBits(kEventHotKeyExclusive),
            &reference
        )
        if status == noErr, let reference {
            hotKeyReference = reference
            registrationStatus = .registered
        } else {
            registrationStatus = .failed(status == noErr ? OSStatus(paramErr) : status)
        }
    }

    func unregister() {
        releaseHotKey()
        registrationStatus = nil
    }

    /// Changes the shortcut and registers it again.
    func update(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        register()
    }

    /// Entry point of the Carbon handler; also called directly by tests.
    /// Returns whether the identifier belongs to this manager.
    @discardableResult
    func handleHotKey(_ identifier: EventHotKeyID) -> Bool {
        guard identifier.signature == signature, identifier.id == hotKeyIdentifier else { return false }
        onHotKeyPressed?()
        return true
    }

    private func releaseHotKey() {
        if let hotKeyReference {
            UnregisterEventHotKey(hotKeyReference)
        }
        hotKeyReference = nil
    }

    private func installEventHandlerIfNeeded() -> Bool {
        guard eventHandlerReference == nil else { return true }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var reference: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            globalHotkeyEventHandler,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &reference
        )
        guard status == noErr, let reference else {
            registrationStatus = .failed(status == noErr ? OSStatus(paramErr) : status)
            return false
        }
        eventHandlerReference = reference
        return true
    }

    private func removeEventHandler() {
        if let eventHandlerReference {
            RemoveEventHandler(eventHandlerReference)
        }
        eventHandlerReference = nil
    }
}

/// Carbon callback (a C function pointer cannot capture context). Application event
/// handlers run on the main thread.
private func globalHotkeyEventHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }

    var identifier = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &identifier
    )
    guard status == noErr else { return status }

    let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData)
    let handled = MainActor.assumeIsolated {
        manager.takeUnretainedValue().handleHotKey(identifier)
    }
    return handled ? noErr : OSStatus(eventNotHandledErr)
}
