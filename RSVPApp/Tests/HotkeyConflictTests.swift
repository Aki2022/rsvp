import Carbon
import Foundation
import XCTest
@testable import RSVPClipboard

/// Registers shortcuts for real with the system. A rarely used combination
/// (Control+Option+Command+Shift+F12) is used so a developer's own shortcuts do not interfere.
@MainActor
final class HotkeyConflictTests: XCTestCase {
    private static let testKeyCode: UInt32 = 111 // F12
    private static let testModifiers = UInt32(controlKey | optionKey | cmdKey | shiftKey)

    private func makeManager(identifier: UInt32 = 41) -> GlobalHotkeyManager {
        GlobalHotkeyManager(
            keyCode: Self.testKeyCode,
            carbonModifiers: Self.testModifiers,
            signature: 0x5453_5431, // 'TST1'
            hotKeyIdentifier: identifier
        )
    }

    func testDefaultsAreControlOptionR() {
        XCTAssertEqual(GlobalHotkeyManager.defaultKeyCode, 15)
        XCTAssertEqual(GlobalHotkeyManager.defaultCarbonModifiers, UInt32(controlKey | optionKey))
        let manager = GlobalHotkeyManager()
        XCTAssertEqual(manager.keyCode, 15)
        XCTAssertEqual(manager.carbonModifiers, UInt32(controlKey | optionKey))
        XCTAssertNil(manager.registrationStatus)
    }

    func testRegistersAFreeCombinationAndCanBeUnregistered() {
        let manager = makeManager()
        manager.register()
        XCTAssertEqual(manager.registrationStatus, .registered)
        manager.unregister()
        XCTAssertNil(manager.registrationStatus)
        // Registering again after unregister works (the combination was released).
        manager.register()
        XCTAssertEqual(manager.registrationStatus, .registered)
        manager.unregister()
    }

    func testPressedCallbackFiresOnlyForTheManagersOwnIdentifier() {
        let manager = makeManager(identifier: 42)
        var presses = 0
        manager.onHotKeyPressed = { presses += 1 }

        XCTAssertTrue(manager.handleHotKey(EventHotKeyID(signature: 0x5453_5431, id: 42)))
        XCTAssertFalse(manager.handleHotKey(EventHotKeyID(signature: 0x5453_5431, id: 43)))
        XCTAssertFalse(manager.handleHotKey(EventHotKeyID(signature: 0x4F54_4852, id: 42)))
        XCTAssertEqual(presses, 1)
    }

    func testUpdateMovesTheRegistration() {
        let manager = makeManager()
        manager.register()
        manager.update(keyCode: 105, carbonModifiers: Self.testModifiers) // F13
        XCTAssertEqual(manager.keyCode, 105)
        XCTAssertEqual(manager.registrationStatus, .registered)
        manager.unregister()
    }

    /// `RegisterEventHotKey` reports a conflict with `eventHotKeyExistsErr` when the
    /// combination is already registered inside the same process. The manager must
    /// publish that as `.failed`, keep the first owner working, and recover after release.
    func testConflictingRegistrationIsReportedAndClearsOnRelease() {
        let owner = makeManager(identifier: 51)
        owner.register()
        XCTAssertEqual(owner.registrationStatus, .registered)

        let contender = GlobalHotkeyManager(
            keyCode: Self.testKeyCode,
            carbonModifiers: Self.testModifiers,
            signature: 0x5453_5433, // 'TST3'
            hotKeyIdentifier: 52
        )
        contender.register()
        guard case let .failed(status)? = contender.registrationStatus else {
            XCTFail("expected a conflict, got \(String(describing: contender.registrationStatus))")
            return
        }
        XCTAssertNotEqual(status, 0)
        XCTAssertEqual(status, OSStatus(eventHotKeyExistsErr))
        XCTAssertFalse(contender.isRegistered)
        XCTAssertEqual(owner.registrationStatus, .registered)

        owner.unregister()
        contender.register()
        XCTAssertEqual(contender.registrationStatus, .registered)
        contender.unregister()
    }

    /// When another process registers the same combination exclusively
    /// (`kEventHotKeyExclusive`), `RegisterEventHotKey` returns `eventHotKeyExistsErr`
    /// and the manager reports `.failed`, then recovers once the helper exits.
    func testAnotherProcessHoldingExclusiveHotKeyFailsRegistration() throws {
        let helper = try HotkeyHelperProcess(keyCode: Self.testKeyCode, modifiers: Self.testModifiers)
        defer { helper.stop() }
        try helper.waitUntilRegistered()
        XCTAssertTrue(helper.log.contains("STATUS 0"), "the helper itself must own the combination: \(helper.log)")

        let manager = makeManager()
        manager.register()
        guard case let .failed(status)? = manager.registrationStatus else {
            XCTFail("expected a cross-process exclusive conflict, got \(String(describing: manager.registrationStatus))")
            return
        }
        XCTAssertEqual(status, OSStatus(eventHotKeyExistsErr))
        XCTAssertFalse(manager.isRegistered)

        helper.stop()
        manager.register()
        XCTAssertEqual(manager.registrationStatus, .registered)
        manager.unregister()
    }
}

/// Compiles and runs a tiny helper that owns a global shortcut, like another app would.
private final class HotkeyHelperProcess: @unchecked Sendable {
    enum HelperError: Error, CustomStringConvertible {
        case compileFailed(String)
        case registrationFailed(String)
        case timedOut(String)

        var description: String {
            switch self {
            case let .compileFailed(output): "helper did not compile: \(output)"
            case let .registrationFailed(output): "helper could not register the shortcut: \(output)"
            case let .timedOut(output): "helper did not report in time: \(output)"
            }
        }
    }

    private static let source = """
    import Carbon
    import Foundation

    setvbuf(stdout, nil, _IOLBF, 0)
    let arguments = CommandLine.arguments
    guard arguments.count == 3, let keyCode = UInt32(arguments[1]), let modifiers = UInt32(arguments[2]) else {
        print("BAD_ARGUMENTS")
        exit(2)
    }
    var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in noErr }, 1, &eventType, nil, nil)
    var reference: EventHotKeyRef?
    let status = RegisterEventHotKey(keyCode, modifiers, EventHotKeyID(signature: 0x48454C50, id: 7), GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &reference)
    print("STATUS \\(status)")
    if status != 0 { exit(1) }
    RunLoop.main.run()
    """

    private let directory: URL
    private let process = Process()
    private let output = Pipe()
    private var collected = Data()
    private let lock = NSLock()
    private let registered = DispatchSemaphore(value: 0)
    private var stopped = false

    init(keyCode: UInt32, modifiers: UInt32) throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rsvp-hotkey-helper-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let sourceURL = directory.appendingPathComponent("main.swift")
        let binaryURL = directory.appendingPathComponent("helper")
        try Self.source.write(to: sourceURL, atomically: true, encoding: .utf8)

        let compiler = Process()
        let compilerOutput = Pipe()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
        compiler.arguments = ["-Onone", "-module-cache-path", directory.appendingPathComponent("cache").path,
                              sourceURL.path, "-o", binaryURL.path]
        compiler.standardOutput = compilerOutput
        compiler.standardError = compilerOutput
        try compiler.run()
        let compilerText = String(decoding: compilerOutput.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        compiler.waitUntilExit()
        guard compiler.terminationStatus == 0 else {
            try? FileManager.default.removeItem(at: directory)
            throw HelperError.compileFailed(compilerText)
        }

        process.executableURL = binaryURL
        process.arguments = [String(keyCode), String(modifiers)]
        process.standardOutput = output
        process.standardError = output
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let self else { return }
            self.lock.lock()
            self.collected.append(data)
            let text = String(decoding: self.collected, as: UTF8.self)
            self.lock.unlock()
            if text.contains("STATUS ") { self.registered.signal() }
        }
        do {
            try process.run()
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    var log: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: collected, as: UTF8.self)
    }

    func waitUntilRegistered(timeout: TimeInterval = 30) throws {
        guard registered.wait(timeout: .now() + timeout) == .success else {
            throw HelperError.timedOut(log)
        }
        guard log.contains("STATUS 0") else { throw HelperError.registrationFailed(log) }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        output.fileHandleForReading.readabilityHandler = nil
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
        try? FileManager.default.removeItem(at: directory)
    }

    deinit { stop() }
}
