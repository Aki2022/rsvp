import Foundation
import RSVPCore
import XCTest
@testable import RSVPClipboard

@MainActor
final class ProviderRouterTests: XCTestCase {
    private var tempDir: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var settings: SettingsStore!
    private var promptStore: PromptStore!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rsvp-router-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        suiteName = "com.rsvpclipboard.tests.router.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        settings = SettingsStore(defaults: defaults)
        promptStore = PromptStore(baseDirectory: tempDir)
        try promptStore.ensureInitialFiles()
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testMissingPromptFailsLoudlyWithoutFallbackToDefault() async throws {
        settings.appLanguage = .japanese
        settings.selectedProvider = .appleFoundationModels
        let summaryURL = promptStore.promptURL(feature: .summary, language: .japanese)
        try FileManager.default.removeItem(at: summaryURL)

        let fakeProvider = StubProvider(kind: .appleFoundationModels, availability: .available) { _ in
            XCTFail("provider must not be invoked when prompt file is missing")
            return "unused"
        }
        let router = ProviderRouter(
            settingsStore: settings,
            promptStore: promptStore,
            providers: [.appleFoundationModels: fakeProvider]
        )

        let hooks = router.makeReaderHooks()
        do {
            _ = try await hooks.summary?("本文")
            XCTFail("expected missing prompt failure")
        } catch let error as ReaderAIError {
            XCTAssertTrue(error.detail.contains("初期値に戻す"), error.detail)
        }
    }

    func testJapaneseTextGetsTheJapanesePromptEvenWithEnglishScreens() async throws {
        settings.appLanguage = .english
        let captured = try await capturedRequest(.quiz, source: "木桶の仕込みと微生物の多様性について社長に話を聞いた。")
        XCTAssertEqual(captured.language, .japanese)
        XCTAssertEqual(captured.userPrompt, PromptStore.defaultContent(for: .quiz, language: .japanese))
    }

    func testEnglishTextGetsTheEnglishPromptEvenWithJapaneseScreens() async throws {
        settings.appLanguage = .japanese
        let captured = try await capturedRequest(.summary, source: "The committee approved the adaptation plan last week.")
        XCTAssertEqual(captured.language, .english)
        XCTAssertEqual(captured.userPrompt, PromptStore.defaultContent(for: .summary, language: .english))
    }

    func testTextWithoutLettersFallsBackToTheAppLanguage() async throws {
        settings.appLanguage = .japanese
        let captured = try await capturedRequest(.summary, source: "2026-12-19 12:00 / 3.14 %")
        XCTAssertEqual(captured.language, .japanese)
    }

    private func capturedRequest(_ feature: PromptFeature, source: String) async throws -> AIRequest {
        settings.selectedProvider = .claudeCode
        let recorder = RequestRecorder()
        let fake = StubProvider(kind: .claudeCode, availability: .available) { request in
            recorder.record(request)
            return feature == .quiz ? #"{"questions": []}"# : "ok"
        }
        let router = ProviderRouter(settingsStore: settings, promptStore: promptStore, providers: [.claudeCode: fake])
        let hooks = router.makeReaderHooks()
        switch feature {
        case .summary: _ = try await hooks.summary?(source)
        case .quiz: _ = try? await hooks.quiz?(source, 3)
        case .diagram: _ = try await hooks.diagram?(source)
        }
        return try XCTUnwrap(recorder.lastRequest)
    }

    func testLanguageSettingSelectsPromptLanguageAndPassesToProvider() async throws {
        settings.appLanguage = .english
        settings.selectedProvider = .claudeCode

        let recorder = RequestRecorder()
        let fakeClaude = StubProvider(kind: .claudeCode, availability: .available) { request in
            recorder.record(request)
            return "English summary"
        }
        let router = ProviderRouter(
            settingsStore: settings,
            promptStore: promptStore,
            providers: [.claudeCode: fakeClaude]
        )

        let output = try await router.makeReaderHooks().summary?("Some article text.")
        XCTAssertEqual(output, "English summary")
        let captured = try XCTUnwrap(recorder.lastRequest)
        XCTAssertEqual(captured.language, .english)
        XCTAssertEqual(captured.feature, .summary)
        XCTAssertEqual(captured.userPrompt, PromptStore.defaultContent(for: .summary, language: .english))
    }

    func testFailureSuggestsAvailableAlternativeWithoutAutoSwitching() async throws {
        settings.appLanguage = .english
        settings.selectedProvider = .appleFoundationModels

        let afmCalls = CallCounter()
        let claudeCalls = CallCounter()
        let afm = StubProvider(kind: .appleFoundationModels, availability: .unavailable(reason: "off")) { _ in
            afmCalls.increment()
            throw AIError.rateLimited(resetAt: Date(timeIntervalSince1970: 1_800_000_000))
        }
        let claude = StubProvider(kind: .claudeCode, availability: .available) { _ in
            claudeCalls.increment()
            return "should never run automatically"
        }
        let router = ProviderRouter(
            settingsStore: settings,
            promptStore: promptStore,
            providers: [.appleFoundationModels: afm, .claudeCode: claude]
        )

        do {
            _ = try await router.makeReaderHooks().summary?("Hello world")
            XCTFail("expected rateLimited failure")
        } catch let error as ReaderAIError {
            XCTAssertEqual(afmCalls.count, 1)
            XCTAssertEqual(claudeCalls.count, 0, "must never auto-switch providers")
            XCTAssertTrue(error.detail.contains("Claude Code"), error.detail)
            XCTAssertEqual(settings.selectedProvider, .appleFoundationModels)
        }
    }

    func testCliFailurePreservesRedactedDiagnosticForDKey() async throws {
        settings.appLanguage = .japanese
        settings.selectedProvider = .claudeCode

        let claude = StubProvider(kind: .claudeCode, availability: .available) { _ in
            throw AIError.cliOrAuth(detail: "認証設定を確認してください", safeDiagnostic: "safe stderr excerpt")
        }
        let router = ProviderRouter(
            settingsStore: settings,
            promptStore: promptStore,
            providers: [.claudeCode: claude]
        )

        do {
            _ = try await router.makeReaderHooks().quiz?("本文", 3)
            XCTFail("expected cliOrAuth error")
        } catch let error as ReaderAIError {
            XCTAssertTrue(error.detail.contains("認証設定"), error.detail)
            XCTAssertEqual(error.diagnostic, "safe stderr excerpt")
        }
    }

    func testQuizHookDecodesJSONIntoQuiz() async throws {
        settings.appLanguage = .japanese
        settings.selectedProvider = .appleFoundationModels

        let sampleQuiz = Quiz(questions: [
            QuizQuestion(question: "Q1", choices: QuizChoices(a: "A1", b: "B1", c: "C1"), correctAnswer: .a, explanation: "E1"),
            QuizQuestion(question: "Q2", choices: QuizChoices(a: "A2", b: "B2", c: "C2"), correctAnswer: .b, explanation: "E2"),
            QuizQuestion(question: "Q3", choices: QuizChoices(a: "A3", b: "B3", c: "C3"), correctAnswer: .c, explanation: "E3"),
        ])
        let json = String(decoding: try JSONEncoder().encode(sampleQuiz), as: UTF8.self)
        let afm = StubProvider(kind: .appleFoundationModels, availability: .available) { _ in json }
        let router = ProviderRouter(
            settingsStore: settings,
            promptStore: promptStore,
            providers: [.appleFoundationModels: afm]
        )

        let decoded = try await router.makeReaderHooks().quiz?("本文", 3)
        XCTAssertEqual(decoded?.questions.count, 3)
        XCTAssertEqual(decoded?.questions.first?.question, "Q1")
    }

    func testAvailabilityMapReportsAllProviders() async {
        let afm = StubProvider(kind: .appleFoundationModels, availability: .available) { _ in "" }
        let claude = StubProvider(kind: .claudeCode, availability: .unavailable(reason: "not set")) { _ in "" }
        let router = ProviderRouter(
            settingsStore: settings,
            promptStore: promptStore,
            providers: [.appleFoundationModels: afm, .claudeCode: claude]
        )

        let map = await router.availabilityMap()
        XCTAssertEqual(map[.appleFoundationModels], .available)
        XCTAssertEqual(map[.claudeCode], .unavailable(reason: "not set"))
        if case .unavailable? = map[.codex] {
            // expected when custom providers map omits .codex
        } else {
            XCTFail("expected unavailable when codex omitted")
        }
    }

    func testDefaultProvidersWireCodexCLIPathSetting() async throws {
        let executable = tempDir.appendingPathComponent("fake-codex")
        try "#!/bin/sh\nexit 0\n".write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)

        settings.codexCLIPath = executable.path
        let router = ProviderRouter(settingsStore: settings, promptStore: promptStore)
        let availableMap = await router.availabilityMap()
        XCTAssertEqual(availableMap[.codex], .available)

        settings.codexCLIPath = tempDir.appendingPathComponent("missing-codex").path
        let missingMap = await router.availabilityMap()
        if case .unavailable(let reason)? = missingMap[.codex] {
            XCTAssertFalse(reason.contains("Wave 4"), reason)
        } else {
            XCTFail("expected unavailable when configured codex path does not exist")
        }
    }
}

private struct StubProvider: AIProvider {
    let kind: AIProviderKind
    let availabilityState: ProviderAvailability
    let handler: @Sendable (AIRequest) async throws -> String

    init(
        kind: AIProviderKind,
        availability: ProviderAvailability,
        handler: @escaping @Sendable (AIRequest) async throws -> String
    ) {
        self.kind = kind
        self.availabilityState = availability
        self.handler = handler
    }

    func availability() async -> ProviderAvailability { availabilityState }

    func generate(_ request: AIRequest) async throws -> String {
        try await handler(request)
    }
}

private final class RequestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: AIRequest?

    func record(_ request: AIRequest) {
        lock.lock()
        defer { lock.unlock() }
        stored = request
    }

    var lastRequest: AIRequest? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

private final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() {
        lock.lock()
        defer { lock.unlock() }
        value += 1
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
